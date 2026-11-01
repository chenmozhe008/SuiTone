import Foundation
import Testing
@testable import PhotoEdit

/// 选区也要能撤销：以前只有照片参数进撤销栈，画完选区按 ⌘Z 是灰的。
@MainActor @Suite struct SelectionUndoTests {
    private var engineRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func makeStore() -> WorkspaceStore {
        let folder = engineRoot.appendingPathComponent("tmp/undo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = WorkspaceStore(engine: EngineClient(root: engineRoot))
        store.libraryDirectory = folder.appendingPathComponent("catalog")
        return store
    }

    /// 手动压一条选区记录，验证 undo/redo 的分支，不依赖真的导入照片。
    private func pushSelectionChange(_ store: WorkspaceStore, to parts: [SelectionPart]) {
        var change = WorkspaceChange(label: "标记 \(parts.count) 处", before: [:], after: [:])
        change.selectionBefore = []
        change.selectionAfter = parts
        store.undoChanges = [change]
        store.redoChanges = []
    }

    @Test @MainActor func testSelectionCanBeUndoneAndRedone() async throws {
        let store = makeStore()
        let part = SelectionPart(box: [0.1, 0.1, 0.3, 0.4])
        store.selectionParts = [part]
        pushSelectionChange(store, to: [part])

        #expect(store.canUndo)
        store.undo()
        #expect(store.selectionParts.isEmpty)
        #expect(store.canRedo)

        store.redo()
        #expect(store.selectionParts == [part])
        #expect(store.canUndo)
    }

    @Test @MainActor func testUndoRestoresEveryMarkInOrder() async throws {
        let store = makeStore()
        let first = SelectionPart(point: [0.2, 0.3])
        let second = SelectionPart(box: [0.5, 0.5, 0.8, 0.8])
        store.selectionParts = [first, second]
        pushSelectionChange(store, to: [first, second])

        store.undo()
        #expect(store.selectionParts.isEmpty)
        store.redo()
        #expect(store.selectionParts.map(\.kind) == ["点选物体", "方框"])
    }

    @Test @MainActor func testEscapeLeavesSelectionPage() async throws {
        let store = makeStore()
        store.selectionForAI = true
        store.inspectorTab = "selection"
        store.escapeCurrent()
        #expect(store.inspectorTab == "aiedit")
        #expect(store.focusAIEditor)
    }

    @Test @MainActor func testMarkCenterSitsInsideItsBox() {
        let part = SelectionPart(box: [0.2, 0.4, 0.6, 0.8])
        #expect(part.center[0] > 0.39 && part.center[0] < 0.41)
        #expect(part.center[1] > 0.59 && part.center[1] < 0.61)
        #expect(SelectionPart(point: [0.3, 0.7]).center == [0.3, 0.7])
    }
}
