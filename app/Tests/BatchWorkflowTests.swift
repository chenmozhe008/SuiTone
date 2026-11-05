import AppKit
import Foundation
import Testing
@testable import PhotoEdit

/// 标记、筛选和分组同步。
@MainActor @Suite struct BatchWorkflowTests {
    private func store(_ names: [String]) -> WorkspaceStore {
        let store = WorkspaceStore(engine: EngineClient(root: URL(fileURLWithPath: NSTemporaryDirectory())))
        store.libraryDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("batch-\(UUID().uuidString)")
        store.photos = names.map { name in
            let path = "/tmp/" + name
            return PhotoRecord(imported: ImportedPhoto(id: name, path: path, name: name + ".jpg", thumbnail: path, original: path, width: 10, height: 10, similarTo: nil), assetID: name)
        }
        store.currentID = store.photos.first?.id
        store.selectedIDs = Set(store.photos.prefix(1).map(\.id))
        return store
    }

    @Test func marksMoveBetweenFiltersAndClear() {
        let s = store(["a", "b", "c"])
        s.mark(picked: true, excluded: false)
        #expect(s.photoCount(.picked) == 1 && s.photoCount(.unmarked) == 2)
        s.mark(picked: false, excluded: true)
        #expect(s.photoCount(.picked) == 0 && s.photoCount(.excluded) == 1)
        s.mark(picked: false, excluded: false)
        #expect(s.photoCount(.unmarked) == 3)
    }

    @Test func markingUnderAFilterAdvancesToTheNextMatch() {
        let s = store(["a", "b", "c"])
        s.setPhotoFilter(.unmarked)
        s.mark(picked: true, excluded: false)
        #expect(s.currentID == "b")
        #expect(s.visiblePhotos.map(\.id) == ["b", "c"])
    }

    @Test func excludedSelectionCanBeRestoredAsABatch() {
        let s = store(["a", "b", "c"])
        s.selectedIDs = ["a", "b"]
        s.mark(picked: false, excluded: true)
        #expect(s.photoCount(.excluded) == 2)
        s.mark(picked: false, excluded: false)
        #expect(s.photoCount(.excluded) == 0)
    }

    @Test func stepPhotoOnlyWalksVisiblePhotos() {
        let s = store(["a", "b", "c"])
        s.photos[1].excluded = true
        s.setPhotoFilter(.unmarked)
        s.stepPhoto(1)
        #expect(s.currentID == "c")
    }

    @Test func syncCopiesOnlyChosenGroupsAndKeepsOwnCrop() {
        let s = store(["a", "b"])
        s.photos[0].parameters.contrast = 0.4
        s.photos[0].parameters.temperature = 0.3
        s.photos[0].parameters.crop = [0, 0, 1, 0.5]
        s.photos[1].parameters.crop = [0, 0, 0.5, 1]
        s.photos[0].lookName = "人像胶片"
        s.photos[1].lookName = "原图"
        s.selectedIDs = ["a", "b"]
        s.synchronize([.light])
        #expect(s.photos[1].parameters.contrast == 0.4)
        #expect(s.photos[1].parameters.temperature == 0)
        #expect(s.photos[1].parameters.crop == [0, 0, 0.5, 1])
        #expect(s.photos[1].lookName == "原图")
    }

    @Test func wholeLookSyncCarriesTheLookName() {
        let s = store(["a", "b"])
        s.photos[0].lookName = "人像胶片"
        s.selectedIDs = ["a", "b"]
        s.synchronize([.light, .color, .look])
        #expect(s.photos[1].lookName == "人像胶片")
    }

    @Test func regionSyncKeepsTheTargetsOwnManualSelection() {
        let s = store(["a", "b"])
        var own = LocalAdjustment(); own.exposure = 0.5
        var sky = LocalAdjustment(); sky.temperature = 0.2
        s.photos[1].parameters.local["selected"] = own
        s.photos[0].parameters.local["sky"] = sky
        s.selectedIDs = ["a", "b"]
        s.synchronize([.regions])
        #expect(s.photos[1].parameters.local["sky"]?.temperature == 0.2)
        #expect(s.photos[1].parameters.local["selected"]?.exposure == 0.5)
    }

    @Test func pasteAppliesCopiedSettingsToTheCurrentPhoto() {
        let s = store(["a", "b"])
        s.syncGroups = [.color]
        s.photos[0].parameters.temperature = 0.3
        s.copySettings()
        s.selectedIDs = ["b"]; s.currentID = "b"
        s.pasteSettings()
        #expect(s.photos[1].parameters.temperature == 0.3)
    }

    @Test func exportOptionsRoundTripAndOldRecipesKeepDefaults() throws {
        var options = ExportOptions()
        options.quality = 80; options.longEdge = 2048; options.sharpen = "screen"
        options.rename = ExportRename(text: "作品", start: 7); options.subfolder = "成片"
        options.watermark = ExportWatermark(text: "SuiTone")
        let decoded = try JSONDecoder().decode(ExportOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
        let old = try JSONDecoder().decode(ExportOptions.self, from: Data(#"{"format":"png","infoBar":true,"place":"西吉"}"#.utf8))
        #expect(old.quality == 94 && old.longEdge == 0 && old.metadata && old.rename == nil && old.infoBar)
    }

    @Test func exportOptionsReachTheEngineInItsKeys() throws {
        var options = ExportOptions(); options.longEdge = 1000; options.onConflict = "skip"
        let object = try EngineClient.object(options)
        #expect(object["long_edge"] as? Int == 1000)
        #expect(object["on_conflict"] as? String == "skip")
    }

    @Test func userPresetsAddSelectAndRemove() {
        let s = store(["a"])
        s.exportPresets = []
        s.exportOptions.quality = 70
        s.addExportPreset(named: "  小图  ")
        #expect(s.exportPresets.map(\.name) == ["小图"] && s.selectedExportPreset == s.exportPresets[0].id)
        s.selectExportPreset(ExportPreset.builtins[2])
        #expect(s.exportOptions.format == "png")
        s.selectExportPreset(s.exportPresets[0])
        #expect(s.exportOptions.quality == 70)
        s.removeSelectedExportPreset()
        #expect(s.exportPresets.isEmpty && s.selectedExportPreset == ExportPreset.builtins[0].id)
    }

    @Test func exportSummaryStatesSkippedAndFailed() {
        let result = ExportResponse(directory: "/tmp", files: ["a"], lutNote: "", failed: [ExportFailure(name: "b", error: "x")], skipped: 2)
        #expect(WorkspaceStore.exportSummary(result) == "已导出 1 张，跳过已有 2 张，失败 1 张")
    }

    @Test func autoImportWaitsUntilAFileStopsGrowing() {
        let seen: Set<String> = ["old.jpg"]
        #expect(WorkspaceStore.readyPaths(current: ["old.jpg": 9, "a.jpg": 10], previous: ["old.jpg": 9, "a.jpg": 5], seen: seen).isEmpty)
        #expect(WorkspaceStore.readyPaths(current: ["a.jpg": 10], previous: ["a.jpg": 10], seen: seen) == ["a.jpg"])
        #expect(WorkspaceStore.readyPaths(current: ["a.jpg": 0], previous: ["a.jpg": 0], seen: seen).isEmpty)
        #expect(WorkspaceStore.readyPaths(current: ["old.jpg": 9], previous: ["old.jpg": 9], seen: seen).isEmpty)
    }

    @Test func folderScanOnlySeesPhotosInTheFirstLevel() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        let nested = folder.appendingPathComponent("子目录")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1, 2]).write(to: folder.appendingPathComponent("a.JPG"))
        try Data([1]).write(to: folder.appendingPathComponent("b.txt"))
        try Data([1]).write(to: nested.appendingPathComponent("c.jpg"))
        let found = WorkspaceStore.folderPhotos(folder.path)
        #expect(found.count == 1 && found.values.first == 2 && found.keys.first?.hasSuffix("a.JPG") == true)
    }
}
