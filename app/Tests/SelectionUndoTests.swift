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

    @Test func testUndoingNewLocalMaskClosesItsControls() {
        let store = makeStore()
        let imported = ImportedPhoto(id: "fixture", path: "/fixture.jpg", name: "fixture.jpg",
            thumbnail: "", original: "", width: 60, height: 80, similarTo: nil)
        store.photos = [PhotoRecord(imported: imported, assetID: imported.id)]
        store.currentID = imported.id
        let key = "selection-0123456789ab"
        store.change("保存局部选区") { $0.manualMasks[key] = RemovalOperation(box: [0.1, 0.1, 0.8, 0.8]) }
        store.localRegion = key
        store.undo()
        store.previewTask?.cancel()
        #expect(store.current?.parameters.manualMasks[key] == nil)
        #expect(store.localRegion == nil && store.localOutline == nil)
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

    @Test @MainActor func testAnnotationsSurviveReturningToAIEditAndClearWhenLeaving() {
        let store = makeStore()
        let annotation = AIAnnotation(kind: "text", points: [[0.3, 0.4]], color: "yellow", text: "加树")
        store.aiAnnotations = [annotation]
        store.finishRepairTransition(to: "aiedit")
        #expect(store.aiAnnotations == [annotation])
        store.leaveAIEdit()
        #expect(store.aiAnnotations.isEmpty)
    }

    @Test @MainActor func testAIMarkingStaysOnEditPage() {
        let store = makeStore()
        store.inspectorTab = "aiedit"
        store.openAISelection()
        #expect(store.inspectorTab == "aiedit")
        #expect(store.selectionForAI)
        #expect(store.repairEnabled)
    }

    @Test func testTextHitTestingFollowsTheTextBox() {
        let size = CGSize(width: 800, height: 600)
        let items = [AIAnnotation(kind: "text", points: [[0.25, 0.4]], color: "yellow", text: "你好")]
        // 框内（含 4pt 缓冲）算中；框外一点就是空白——点空白是新写一段，不能再把字边算进来。
        #expect(AnnotationTextLayout.hitTest(CGPoint(x: 215, y: 250), in: size, annotations: items) == 0)
        #expect(AnnotationTextLayout.hitTest(CGPoint(x: 197, y: 250), in: size, annotations: items) == 0)
        #expect(AnnotationTextLayout.hitTest(CGPoint(x: 178, y: 250), in: size, annotations: items) == nil)
        #expect(AnnotationTextLayout.hitTest(CGPoint(x: 500, y: 400), in: size, annotations: items) == nil)
    }

    @Test @MainActor func testMarkupUndoRedoClearAndSelectedMarkDelete() {
        let store = makeStore()
        let m1 = SelectionPart(point: [0.3, 0.4], aiMarker: true)
        let m2 = SelectionPart(box: [0.5, 0.5, 0.7, 0.7], aiMarker: true)
        store.selectionParts = [m1]
        store.recordSelection("标记 1 处", before: [])
        store.selectionParts = [m1, m2]
        store.recordSelection("标记 2 处", before: [m1])
        store.aiAnnotations = [AIAnnotation(kind: "arrow", points: [[0.1, 0.1], [0.2, 0.2]], color: "yellow")]
        store.recordAnnotationChange("添加批注", before: [])

        // 点选并单独删除第 1 个标记
        store.selectMark(0)
        #expect(store.selectedMarkIndex == 0)
        store.deleteSelectedMark()
        #expect(store.selectionParts == [m2])
        #expect(store.selectedMarkIndex == nil)

        // 对称撤回 + 反撤回
        #expect(store.canUndoMarkup)
        store.undoMarkup()
        #expect(store.selectionParts == [m1, m2])
        #expect(store.canRedoMarkup)
        store.redoMarkup()
        #expect(store.selectionParts == [m2])

        // 清空可整体撤回与反撤回
        store.clearAllMarkupWithUndo()
        #expect(store.selectionParts.isEmpty && store.aiAnnotations.isEmpty)
        store.undoMarkup()
        #expect(store.selectionParts == [m2] && store.aiAnnotations.count == 1)
        store.redoMarkup()
        #expect(store.selectionParts.isEmpty && store.aiAnnotations.isEmpty)
    }

    @Test @MainActor func testLayerPromptDraftIgnoresBareMarkerTokens() {
        let store = makeStore()
        store.aiDraft = "标记1"
        #expect(store.layerPromptDraft.isEmpty)
        store.aiDraft = "标记1 标记2 把主体与背景分开"
        #expect(store.layerPromptDraft == "把主体与背景分开")
    }

    @Test func testCanvasMarkHitTestFindsPointBoxAndArrow() {
        let size = CGSize(width: 1000, height: 800)
        let parts = [
            SelectionPart(point: [0.25, 0.5], aiMarker: true),
            SelectionPart(box: [0.5, 0.25, 0.7, 0.5], aiMarker: true),
        ]
        #expect(CanvasMarkHitTest.hitTestMark(CGPoint(x: 252, y: 402), in: size, parts: parts, allowBoxInterior: false) == 0)
        #expect(CanvasMarkHitTest.hitTestMark(CGPoint(x: 500, y: 300), in: size, parts: parts, allowBoxInterior: false) == 1)
        #expect(CanvasMarkHitTest.hitTestMark(CGPoint(x: 600, y: 300), in: size, parts: parts, allowBoxInterior: false) == nil)
        #expect(CanvasMarkHitTest.hitTestMark(CGPoint(x: 600, y: 300), in: size, parts: parts, allowBoxInterior: true) == 1)

        let arrows = [AIAnnotation(kind: "arrow", points: [[0.1, 0.1], [0.3, 0.1]], color: "red")]
        #expect(CanvasMarkHitTest.hitTestStrokeAnnotation(CGPoint(x: 200, y: 82), in: size, annotations: arrows) == 0)
        #expect(CanvasMarkHitTest.hitTestStrokeAnnotation(CGPoint(x: 200, y: 200), in: size, annotations: arrows) == nil)

        // 画笔与圈选多边形的命中与整体移动 + 框选四角缩放
        let brushAndLasso = [
            SelectionPart(strokes: [[[0.1, 0.2], [0.2, 0.2]]], radius: 0.03),
            SelectionPart(polygon: [[0.6, 0.6], [0.8, 0.6], [0.8, 0.8], [0.6, 0.8]]),
        ]
        #expect(CanvasMarkHitTest.hitTestPart(CGPoint(x: 150, y: 165), in: size, parts: brushAndLasso, allowBoxInterior: true) == 0)
        #expect(CanvasMarkHitTest.hitTestPart(CGPoint(x: 700, y: 560), in: size, parts: brushAndLasso, allowBoxInterior: true) == 1)
        let movedLasso = CanvasMarkHitTest.movedMark(brushAndLasso[1], dx: 0.05, dy: -0.05)
        #expect(abs((movedLasso.polygon?.first?[0] ?? 0) - 0.65) < 1e-9)
        #expect(abs((movedLasso.polygon?.first?[1] ?? 0) - 0.55) < 1e-9)
        let resized = CanvasMarkHitTest.resizedBox([0.2, 0.2, 0.5, 0.5], corner: "se", to: [0.7, 0.8])
        #expect(resized == [0.2, 0.2, 0.7, 0.8])
    }
}
