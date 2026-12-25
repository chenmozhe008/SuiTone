import Foundation
import Testing
@testable import PhotoEdit

/// 图集（导入批次）要能跨重启：关掉应用再打开，照片、调整、历史记录都还在。
@MainActor @Suite struct LibraryPersistenceTests {
    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGO0qdjCgA0wYRUdtBIAHQ8BeIKmlrAAAAAASUVORK5CYII=")!

    private var engineRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func fixture(_ names: [String]) throws -> (URL, [URL]) {
        let folder = engineRoot.appendingPathComponent("tmp/library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let paths = names.map { folder.appendingPathComponent($0 + ".png") }
        for path in paths { try Self.png.write(to: path) }
        return (folder, paths)
    }

    /// 每个测试一个 store，图集写在测试自己的目录里，并行跑也不打架。
    private func makeStore(_ folder: URL) -> WorkspaceStore {
        let store = WorkspaceStore(engine: EngineClient(root: engineRoot))
        store.libraryDirectory = folder.appendingPathComponent("catalog")
        try? FileManager.default.removeItem(at: store.libraryPath)
        return store
    }

    private func waitUntil(_ seconds: Double = 30, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !condition() { try? await Task.sleep(for: .milliseconds(200)) }
    }

    @Test @MainActor func testAlbumSurvivesRestartWithAdjustmentsAndHistory() async throws {
        let (folder, paths) = try fixture(["first", "second"])
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = makeStore(folder)
        first.importURLs(paths)
        await first.importTask?.value
        #expect(first.photos.count == 2)
        let album = try #require(first.albums.first)
        #expect(album.photos.count == 2)
        #expect(first.currentAlbumID == album.id)

        first.change("测试曝光") { $0.exposure = 0.5; $0.saturation = 1.4 }
        #expect(first.photos[0].parameters.exposure == 0.5)
        #expect(first.albumSteps.count == 1)
        try await Task.sleep(for: .milliseconds(900))   // 等防抖写盘

        // 重启：新实例只读磁盘上的图集（沿用同一个目录，不能清）
        let second = WorkspaceStore(engine: EngineClient(root: engineRoot))
        second.libraryDirectory = first.libraryDirectory
        second.loadLibrary()
        let restored = try #require(second.albums.first)
        #expect(second.albums.count == 1)
        #expect(restored.photos.count == 2)
        #expect(restored.steps.count == 1)
        #expect(restored.photos[0].parameters.exposure == 0.5)

        second.openAlbum(restored)
        await waitUntil { second.photos.count == 2 && second.photos.allSatisfy(\.ready) && second.current?.previewPath != nil }
        #expect(second.photos.count == 2)
        #expect(second.photos.allSatisfy { $0.ready })
        #expect(second.currentAlbumID == restored.id)
        let reopened = try #require(second.photos.first)
        #expect(reopened.parameters.exposure == 0.5)
        #expect(reopened.parameters.saturation == 1.4)
        #expect(second.albumSteps.count == 1)
        let unedited = try #require(second.photos.last)
        #expect(unedited.previewPath == nil && FileManager.default.fileExists(atPath: unedited.imported.original))
        second.selectPhoto(unedited.id, modifiers: [])
        await waitUntil { second.current?.previewPath != nil }
        #expect(second.current?.id == unedited.id && second.current?.previewPath != nil)
        second.previewTask?.cancel()
    }

    @Test @MainActor func testMissingPhotoDoesNotBlockAlbumOrEraseItsRecord() async throws {
        let (folder, paths) = try fixture(["present", "missing"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = makeStore(folder)
        first.importURLs(paths)
        await first.importTask?.value
        let album = try #require(first.albums.first)
        try FileManager.default.removeItem(at: paths[1])
        let second = makeStore(folder)
        second.albums = [album]
        second.openAlbum(album)
        await waitUntil { !second.busy && second.currentAlbumID == album.id }
        #expect(second.photos.count == 2)
        #expect(second.photos.filter(\.isMissing).count == 1)
        #expect(second.error == nil)
        let missingPhotos = second.photos.filter { $0.isMissing }
        let missing = try #require(missingPhotos.first)
        second.selectPhoto(missing.id, modifiers: [])
        #expect(second.current?.isMissing == true)
        #expect(second.targets.isEmpty)
        second.syncAlbum()
        #expect(second.albums.first?.photos.count == 2)
        try Self.png.write(to: paths[1])
        second.openAlbum(try #require(second.albums.first))
        await waitUntil { !second.busy && second.photos.count == 2 && !second.photos.contains(where: \.isMissing) }
        #expect(second.photos.count == 2)
        #expect(second.photos.filter { $0.isMissing }.isEmpty)
        second.previewTask?.cancel()
    }

    @Test @MainActor func testUnreadableOriginalKeepsSavedPhotoAndAdjustments() async throws {
        let (folder, paths) = try fixture(["present", "temporarily-unreadable"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = makeStore(folder)
        first.importURLs(paths)
        await first.importTask?.value
        let edited = try #require(first.photos.last)
        first.selectPhoto(edited.id, modifiers: [])
        first.change("曝光") { $0.exposure = 0.42 }
        let album = try #require(first.currentAlbum)
        try Data("invalid image".utf8).write(to: paths[1], options: .atomic)

        let reopened = makeStore(folder)
        reopened.albums = [album]
        reopened.openAlbum(album)
        await waitUntil { !reopened.busy && reopened.currentAlbumID == album.id }
        #expect(reopened.photos.count == 2)
        #expect(reopened.photos.last?.isMissing == true)
        reopened.syncAlbum()
        #expect(reopened.currentAlbum?.photos.last?.parameters.exposure == 0.42)

        try Self.png.write(to: paths[1], options: .atomic)
        reopened.openAlbum(try #require(reopened.currentAlbum))
        await waitUntil { !reopened.busy && reopened.photos.last?.isMissing == false }
        #expect(reopened.photos.last?.parameters.exposure == 0.42)
    }

    @Test @MainActor func testAlbumWithAllPhotosMissingIsSelectable() async throws {
        let (folder, paths) = try fixture(["missing-only"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = makeStore(folder)
        first.importURLs(paths)
        await first.importTask?.value
        let album = try #require(first.albums.first)
        try FileManager.default.removeItem(at: paths[0])
        let second = makeStore(folder)
        second.albums = [album]
        second.openAlbum(album)
        await waitUntil { !second.busy && second.currentAlbumID == album.id }
        #expect(second.currentAlbumID == album.id)
        #expect(second.current?.isMissing == true)
        #expect(second.error == nil)
        #expect(second.targets.isEmpty)
        second.syncAlbum()
        #expect(second.albums.first?.photos == album.photos)
    }

    @Test @MainActor func testAddingPhotoToAlbumSelectsTheNewOne() async throws {
        let (folder, paths) = try fixture(["first", "second"])
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = makeStore(folder)
        store.importURLs([paths[0]])
        await store.importTask?.value
        let olderID = try #require(store.currentID)
        #expect(store.photos.count == 1)

        // 往已经打开的照片里再补一张：光标要跟到新照片上，不能还停在老的那张。
        store.importURLs([paths[1]])
        await store.importTask?.value
        #expect(store.photos.count == 2)
        let newest = try #require(store.photos.last)
        #expect(newest.id != olderID)
        #expect(store.currentID == newest.id)
        #expect(store.selectedIDs == [newest.id])
        #expect(!store.grid)
        #expect(store.albums.first?.photos.count == 2)
        store.previewTask?.cancel()
    }

    @Test @MainActor func testRemovingSinglePhotoPreservesOriginalAndSelectsNext() async throws {
        let (folder, paths) = try fixture(["first", "second"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        let first = try #require(store.photos.first)
        store.selectPhoto(first.id, modifiers: [])
        store.removePhotoFromAlbum(first.id)
        #expect(store.photos.count == 1)
        #expect(store.currentID == store.photos.first?.id)
        #expect(store.albums.first?.photos.count == 1)
        #expect(FileManager.default.fileExists(atPath: first.imported.path))
        let last = try #require(store.photos.first)
        store.removePhotoFromAlbum(last.id)
        #expect(store.photos.isEmpty)
        #expect(store.albums.isEmpty)
        #expect(store.currentAlbumID == nil)
        store.undo()
        #expect(store.photos.count == 1)
        #expect(store.albums.count == 1)
        #expect(store.currentID == last.id)
        store.undo()
        #expect(store.photos.count == 2)
        #expect(store.photos.first?.id == first.id)
        store.redo()
        #expect(store.photos.count == 1)
        store.redo()
        #expect(store.photos.isEmpty)
        #expect(store.albums.isEmpty)
        #expect(FileManager.default.fileExists(atPath: last.imported.path))
        store.previewTask?.cancel()
    }

    @Test @MainActor func testRemoveAlbumWithUndoRestoresAlbumAndPhotos() async throws {
        let (folder, paths) = try fixture(["one", "two"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        let album = try #require(store.albums.first)

        store.removeAlbumWithUndo(album.id)
        #expect(store.albums.isEmpty)
        #expect(store.photos.isEmpty && store.currentAlbumID == nil)
        #expect(FileManager.default.fileExists(atPath: paths[0].path))

        store.undo()
        #expect(store.albums.count == 1)
        #expect(store.photos.count == 2)
        #expect(store.currentAlbumID == album.id)

        store.redo()
        #expect(store.albums.isEmpty)
        #expect(store.photos.isEmpty)
        store.previewTask?.cancel()
    }

    @Test @MainActor func testRemovalRequestsRequireConfirmationForSingleBatchAndAlbum() async throws {
        let (folder, paths) = try fixture(["a", "b", "c"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        #expect(store.photos.count == 3)

        // 多选 2 张请求移除：尚未执行移除，先挂出确认弹窗且不清空图集
        let firstTwo = [store.photos[0].id, store.photos[1].id]
        store.selectedIDs = Set(firstTwo)
        store.requestRemoveSelectedPhotos()
        #expect(store.photos.count == 3)
        if case .photos(let ids, _, _, let emptiesAlbum) = store.pendingRemoval {
            #expect(ids.count == 2)
            #expect(!emptiesAlbum)
        } else {
            Issue.record("Expected pending photos removal confirmation")
        }

        // 确认后一次移出 2 张，剩余 1 张，⌘Z 一次全部找回
        store.confirmPendingRemoval()
        #expect(store.pendingRemoval == nil)
        #expect(store.photos.count == 1)
        #expect(store.albums.count == 1)
        store.undo()
        #expect(store.photos.count == 3)
        store.redo()
        #expect(store.photos.count == 1)

        // 移除最后 1 张：确认弹窗明确标记 emptiesAlbum == true
        store.requestRemoveSelectedPhotos()
        if case .photos(let ids, _, _, let emptiesAlbum) = store.pendingRemoval {
            #expect(ids.count == 1)
            #expect(emptiesAlbum)
        } else {
            Issue.record("Expected pending last-photo removal confirmation")
        }
        store.confirmPendingRemoval()
        #expect(store.photos.isEmpty)
        #expect(store.albums.isEmpty)
        store.undo()
        #expect(store.photos.count == 1 && store.albums.count == 1)

        // 请求移除整图集：先挂出图集确认框，确认后移除且可 ⌘Z 撤销
        let album = try #require(store.currentAlbum)
        store.requestRemoveAlbum(album)
        #expect(store.albums.count == 1)
        if case .album(let target) = store.pendingRemoval {
            #expect(target.id == album.id)
        } else {
            Issue.record("Expected pending album removal confirmation")
        }
        store.confirmPendingRemoval()
        #expect(store.albums.isEmpty && store.photos.isEmpty)
        store.undo()
        #expect(store.albums.count == 1 && store.photos.count == 1)
        store.previewTask?.cancel()
    }

    @Test @MainActor func testDeletingAlbumLeavesPhotoFilesAlone() async throws {
        let (folder, paths) = try fixture(["only"])
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        let album = try #require(store.albums.first)

        store.deleteAlbum(album.id)
        #expect(store.albums.isEmpty)
        #expect(store.photos.isEmpty && store.currentAlbumID == nil)
        #expect(FileManager.default.fileExists(atPath: paths[0].path))
        store.previewTask?.cancel()
    }

    @Test @MainActor func testRevertingToAStepBringsThatLookBack() async throws {
        let (folder, paths) = try fixture(["step"])
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        store.change("第一步") { $0.exposure = 0.3 }
        store.change("第二步") { $0.exposure = 0.9 }
        #expect(store.albumSteps.count == 2)
        let firstStep = try #require(store.albumSteps.first)

        store.revertToStep(firstStep)
        #expect(try #require(store.photos.first).parameters.exposure == 0.3)
        // 跳转不截断历史：后面的步骤都保留，随时能跳回去
        #expect(store.albumSteps.count == 2)
        // 跳转本身是一步可撤销操作，⌘Z 能退回跳转前（第二步 0.9）
        #expect(store.undoChanges.count == 3)
        store.undo()
        #expect(try #require(store.photos.first).parameters.exposure == 0.9)
        #expect(store.albumSteps.count == 2)
        store.previewTask?.cancel()
    }

    @Test @MainActor func testHistoryTimelineJumpUndoRedoAndFork() async throws {
        let (folder, paths) = try fixture(["timeline"])
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = makeStore(folder)
        store.importURLs(paths)
        await store.importTask?.value
        store.change("第一步") { $0.exposure = 0.2 }
        store.change("第二步") { $0.exposure = 0.5 }
        store.change("第三步") { $0.exposure = 0.8 }
        #expect(store.albumSteps.count == 3)

        // 跳到第一步，后面的步骤保留
        let first = try #require(store.albumSteps.first)
        store.revertToStep(first)
        #expect(try #require(store.photos.first).parameters.exposure == 0.2)
        #expect(store.albumSteps.count == 3)

        // 撤销跳转 → 回到第三步
        store.undo()
        #expect(try #require(store.photos.first).parameters.exposure == 0.8)
        #expect(store.albumSteps.count == 3)

        // 重做跳转 → 再回到第一步，且不新增重复历史
        store.redo()
        #expect(try #require(store.photos.first).parameters.exposure == 0.2)
        #expect(store.albumSteps.count == 3)

        // 停在第一步又改：分叉，砍掉后面那两步，历史保持一条线
        store.change("改头换面") { $0.exposure = 0.6 }
        #expect(try #require(store.photos.first).parameters.exposure == 0.6)
        #expect(store.albumSteps.count == 2)
        store.previewTask?.cancel()
    }
}
