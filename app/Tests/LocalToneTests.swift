import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct LocalToneTests {
    @Test func recognizesSimplePhrasesWithoutDroppingConstraints() {
        #expect(LocalToneCommand.interpret("请只把脸提亮一点，背景不动。") == .faceLight)
        #expect(LocalToneCommand.interpret("把天空压暗一点，保留建筑灯光的暖色") == .darkenSky)
        #expect(LocalToneCommand.interpret("阴影再提两档") == nil)
        #expect(LocalToneCommand.interpret("把阴影提一点，只动我选的") == .liftShadows)
        #expect(LocalToneCommand.interpret("天空暗一点，人物变暖") == nil)
        #expect(LocalToneCommand.interpret("不要把脸提亮一点") == nil)
    }

    @Test func localRequestUsesTheNormalHistoryAndUndoWithoutAProvider() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("tmp/local-tone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGO0qdjCgA0wYRUdtBIAHQ8BeIKmlrAAAAAASUVORK5CYII="))
        let paths = ["first", "second"].map { fixture.appendingPathComponent($0 + ".png") }
        for path in paths { try data.write(to: path) }
        let store = WorkspaceStore(engine: EngineClient(root: root))
        store.libraryDirectory = fixture.appendingPathComponent("catalog")
        store.importURLs(paths)
        await store.importTask?.value
        try #require(store.photos.count == 2)
        #expect(!store.assistantReady)
        let original = try #require(store.current?.parameters)
        store.chatDraft = "把阴影提一点"
        store.sendChat()
        await store.assistantTask?.value
        #expect(store.photos[0].parameters.shadows == 0.15)
        #expect(store.photos[1].parameters.shadows == 0)
        #expect(store.current?.lookName == "本机调色")
        #expect(store.chatMessages.last?.text == "已在本机完成调整。")
        #expect(store.undoChanges.last?.label == "本机调色")
        store.undo()
        store.previewTask?.cancel()
        #expect(store.current?.parameters == original)
    }
}
