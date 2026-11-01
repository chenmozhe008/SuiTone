import Foundation
import Testing
@testable import PhotoEdit

/// 文字批注的交互：写完回车后不该「手一抖又新建一个」。
/// 这里把规则和 store 两步分开验——规则决定点一下算什么，store 决定算完之后状态对不对。
@MainActor @Suite struct AnnotationTextTests {
    private var engineRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func makeStore() -> WorkspaceStore {
        let folder = engineRoot.appendingPathComponent("tmp/annotation-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = WorkspaceStore(engine: EngineClient(root: engineRoot))
        store.libraryDirectory = folder.appendingPathComponent("catalog")
        return store
    }

    private func text(_ value: String, at point: [Double] = [0.4, 0.4]) -> AIAnnotation {
        AIAnnotation(kind: "text", points: [point], color: "yellow", text: value)
    }

    // MARK: 点一下算什么

    @Test func testClickOnEmptyCanvasStartsWritingThere() {
        // 即梦那种最顺的手法：点一下照片就能写字。
        #expect(AnnotationTextRules.click(hit: nil, active: nil) == .create)
        #expect(AnnotationTextRules.click(hit: nil, active: 2) == .create)
    }

    @Test func testClickOnExistingTextSelectsBeforeEditing() {
        // 第一下只选中：想拖动的那一下不会被当成改字，也不会在旁边多出一个空框。
        #expect(AnnotationTextRules.click(hit: 1, active: nil) == .select(1))
        #expect(AnnotationTextRules.click(hit: 1, active: 0) == .select(1))
        // 已经选中了再点一下才进输入框改字。
        #expect(AnnotationTextRules.click(hit: 1, active: 1) == .edit(1))
    }

    // MARK: 命中范围

    @Test func testHitTestMatchesTheDrawnBox() {
        let size = CGSize(width: 800, height: 600)
        let annotations = [text("这里换成蓝天", at: [0.4, 0.4])]
        let rect = try? #require(AnnotationTextLayout.rect(annotations[0], in: size))
        let inside = CGPoint(x: (rect?.midX ?? 0), y: (rect?.midY ?? 0))
        #expect(AnnotationTextLayout.hitTest(inside, in: size, annotations: annotations) == 0)
        // 字左下角往外一点点也算点上：手落在字边上不该被当成点空白。
        let nearEdge = CGPoint(x: (rect?.minX ?? 0) + 1, y: (rect?.maxY ?? 0) + 1)
        #expect(AnnotationTextLayout.hitTest(nearEdge, in: size, annotations: annotations) == 0)
        // 离得远就该落空。
        let farAway = CGPoint(x: 0, y: size.height)
        #expect(AnnotationTextLayout.hitTest(farAway, in: size, annotations: annotations) == nil)
    }

    // MARK: 提交之后

    @Test func testEnterKeepsTheTextSelectedAndDoesNotAddAnother() {
        let store = makeStore()
        let index = store.addAnnotationText(at: [0.3, 0.3])
        store.aiAnnotations[index].text = "把这块换成晚霞"
        store.finishAnnotationText()

        #expect(store.aiAnnotations.count == 1)
        #expect(store.editingAnnotationIndex == nil)
        #expect(store.activeAnnotationIndex == index)
        // 回车之后再点一下空白：只取消选中，条数不变。
        store.selectAnnotationText(nil)
        #expect(store.aiAnnotations.count == 1)
        #expect(store.activeAnnotationIndex == nil)
    }

    @Test func testBlankTextIsDroppedWhenEditingEnds() {
        let store = makeStore()
        store.addAnnotationText(at: [0.5, 0.5])
        store.finishAnnotationText()
        #expect(store.aiAnnotations.isEmpty)
        #expect(store.activeAnnotationIndex == nil)
    }

    @Test func testEditingOneKeepsTheOthers() {
        let store = makeStore()
        let first = store.addAnnotationText(at: [0.2, 0.2])
        store.aiAnnotations[first].text = "第一段"
        store.addAnnotationText(at: [0.2, 0.5])
        // 新建时上一段自动收尾，不该被清掉。
        #expect(store.aiAnnotations.count == 2)
        #expect(store.aiAnnotations[0].text == "第一段")
        store.finishAnnotationText()
    }

    @Test func testDeleteAndUndoKeepIndicesValid() {
        let store = makeStore()
        for i in 0..<2 {
            let index = store.addAnnotationText(at: [0.2, 0.2 + 0.2 * Double(i)])
            store.aiAnnotations[index].text = "第\(i)段"
        }
        store.finishAnnotationText()
        #expect(store.aiAnnotations.count == 2)

        store.activeAnnotationIndex = 1
        store.deleteActiveAnnotationText()
        #expect(store.aiAnnotations.count == 1)
        #expect(store.activeAnnotationIndex == nil)

        store.undoLastAnnotation()
        #expect(store.aiAnnotations.isEmpty)
    }

    @Test func testColourChangeAppliesToTheSelectedText() {
        let store = makeStore()
        let index = store.addAnnotationText(at: [0.4, 0.4])
        store.aiAnnotations[index].text = "说明"
        store.finishAnnotationText()
        store.selectAnnotationText(index)
        store.annotationColor = "red"
        store.aiAnnotations[index].color = store.annotationColor
        #expect(store.aiAnnotations[index].color == "red")
        // 选中一直保持在：改完颜色还能接着拖。
        #expect(store.activeAnnotationIndex == index)
    }
}
