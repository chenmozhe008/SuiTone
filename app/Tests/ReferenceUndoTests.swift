import Foundation
import Testing
@testable import PhotoEdit

/// 参考图和换照片也要能撤销：以前只有照片参数进撤销栈，
/// 删掉一张参考图、改一次学习范围，按 ⌘Z 是灰的，只能重新导入。
@MainActor @Suite struct ReferenceUndoTests {
    private var engineRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func makeStore() -> WorkspaceStore {
        let folder = engineRoot.appendingPathComponent("tmp/reference-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = WorkspaceStore(engine: EngineClient(root: engineRoot))
        store.libraryDirectory = folder.appendingPathComponent("catalog")
        return store
    }

    private func photo(_ id: String) -> ImportedPhoto {
        ImportedPhoto(id: id, path: "/tmp/\(id).jpg", name: id, thumbnail: "/tmp/\(id).jpg",
                      original: "/tmp/\(id).jpg", width: 100, height: 80, similarTo: nil)
    }

    @Test @MainActor func testRemovingAReferenceCanBeUndone() async throws {
        let store = makeStore()
        store.references = [photo("a"), photo("b")]
        store.referenceScopes["b"] = "sky"

        store.removeReference("a")
        #expect(store.references.map(\.id) == ["b"])
        #expect(store.canUndo)

        store.undo()
        #expect(store.references.map(\.id) == ["a", "b"])
        #expect(store.referenceScopes["b"] == "sky")

        store.redo()
        #expect(store.references.map(\.id) == ["b"])
    }

    @Test @MainActor func testScopeChangeIsUndoableAndSkipsNoOps() async throws {
        let store = makeStore()
        store.references = [photo("a")]

        // 选成跟原来一样：不该压一条空的撤销记录。
        store.setReferenceScope("a", "all")
        #expect(!store.canUndo)

        store.setReferenceScope("a", "water")
        #expect(store.referenceScopes["a"] == "water")
        store.undo()
        #expect(store.referenceScopes["a"] == nil)
    }

    @Test @MainActor func testMatchScopeIsUndoable() async throws {
        let store = makeStore()
        store.setMatchOnly("sky")
        #expect(store.matchOnly == "sky")
        store.undo()
        #expect(store.matchOnly == "all")
        store.redo()
        #expect(store.matchOnly == "sky")
    }

    @Test @MainActor func testReferenceImportsGoIntoTheSameUndoStack() async throws {
        let store = makeStore()
        // 模拟一次「添加参考图」完成后记的那一条。
        let before = store.referenceState
        store.references = [photo("a")]
        store.recordReferenceChange("添加参考图", before: before)
        #expect(store.canUndo)
        store.undo()
        #expect(store.references.isEmpty)
    }

    @Test @MainActor func testDeleteKeyOnlySwallowsItsOwnKey() async throws {
        let store = makeStore()
        // 没选区时把 ⌫ 让回系统，别在输入框里删不掉字。
        #expect(!store.deleteLastSelectionPart())

        store.selectionParts = [SelectionPart(box: [0.1, 0.1, 0.4, 0.4]), SelectionPart(point: [0.6, 0.6])]
        #expect(store.deleteLastSelectionPart())
        #expect(store.selectionParts.count == 1)
        store.undo()
        #expect(store.selectionParts.count == 2)
    }

    @Test @MainActor func testArrowKeysStopAtTheEnds() async throws {
        let store = makeStore()
        for id in ["a", "b", "c"] {
            var record = PhotoRecord(imported: photo(id), assetID: id)
            record.ready = false
            store.photos.append(record)
        }
        store.currentID = "b"
        store.selectedIDs = ["b"]

        store.stepPhoto(-1)
        #expect(store.currentID == "a")
        // 已经在第一张，再往左不动。
        store.stepPhoto(-1)
        #expect(store.currentID == "a")

        store.stepPhoto(1)
        store.stepPhoto(1)
        #expect(store.currentID == "c")
        store.stepPhoto(1)
        #expect(store.currentID == "c")
    }
}
