import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct LocalToneTests {
    @Test func recognizesSimplePhrasesWithoutDroppingConstraints() {
        #expect(LocalToneCommand.interpret("请只把脸提亮一点，背景不动。") == [.faceLight])
        #expect(LocalToneCommand.interpret("把天空压暗一点，保留建筑灯光的暖色") == [.darkenSky])
        #expect(LocalToneCommand.interpret("阴影再提两档") == nil)
        #expect(LocalToneCommand.interpret("把阴影提一点，只动我选的") == [.liftShadows])
        #expect(LocalToneCommand.interpret("天空暗一点，人物变暖") == nil)
        #expect(LocalToneCommand.interpret("不要把脸提亮一点") == nil)
        #expect(LocalToneCommand.interpret("把痘印淡一点，保留毛孔") == [.fadeSkinSpots])
        #expect(LocalToneCommand.interpret("把痘印淡一点，背景也换了") == nil)
        #expect(LocalToneCommand.interpret("把合影里暗的脸提亮一点，亮的脸不动") == [.balanceGroupFaces])
        #expect(LocalToneCommand.interpret("照参考图调肤色，背景不动，只动我选的") == [.matchSkinReference])
        #expect(LocalToneCommand.interpret("照参考图调肤色，天空压暗") == nil)
        #expect(LocalToneCommand.interpret("不要照参考图调肤色") == nil)
    }

    @Test func combinesFaceAndSkyWithoutIgnoringScopeOrOtherInstructions() {
        #expect(LocalToneCommand.interpret("只动我选的，帮我先把脸提亮一点再把天空压暗一点，灯光别动。")
                == [.faceLight, .darkenSky])
        #expect(LocalToneCommand.interpret("天空暗一点，然后把人脸稍微提亮一点，其他不动") == [.darkenSky, .faceLight])
        #expect(LocalToneCommand.interpret("脸亮一点，天空暗一点，背景不动") == nil)
        #expect(LocalToneCommand.interpret("只把脸亮一点，天空暗一点") == nil)
        #expect(LocalToneCommand.interpret("脸亮一点，天空暗一点，只动天空") == nil)
        #expect(LocalToneCommand.interpret("脸亮一点，天空暗一点，衣服变暖一点") == nil)
        #expect(LocalToneCommand.interpret("脸亮一点，别把天空压暗一点") == nil)
        #expect(LocalToneCommand.interpret("脸亮一点，脸提亮一点") == nil)
    }

    @Test func understandsSpokenWordingWithMissingPunctuation() {
        #expect(LocalToneCommand.interpret("麻烦帮我把脸稍微提亮一点背景别动") == [.faceLight])
        #expect(LocalToneCommand.interpret("给人脸稍微提亮点\n背景别动") == [.faceLight])
        #expect(LocalToneCommand.interpret("先把脸稍微亮一点再 把天空压暗一点灯光别动")
                == [.faceLight, .darkenSky])
        #expect(LocalToneCommand.interpret("不要把脸稍微提亮一点背景别动") == nil)
        #expect(LocalToneCommand.interpret("脸稍微提亮一点背景别动还有衣服变暖") == nil)
        #expect(LocalToneCommand.interpret("把阴影提一点背景别动") == nil)
        #expect(LocalToneCommand.interpret("脸稍微亮一点再把天空压暗一点背景别动") == nil)
    }

    @Test func acceptsSkinColorRequestsAndKeepsTheirScope() {
        #expect(LocalToneCommand.interpret("肤色黄气收一点背景别动") == [.skinDeyellow])
        #expect(LocalToneCommand.interpret("帮我把脸稍微提亮一点再把肤色去黄一点，保留皮肤纹理")
                == [.faceLight, .skinDeyellow])
        #expect(LocalToneCommand.interpret("肤色去黄，衣服也去黄") == nil)
        #expect(LocalToneCommand.interpret("肤色去黄，只改我圈的地方") == nil)
        #expect(LocalToneCommand.interpret("肤色去黄，天空压暗一点") == nil)
    }

    @Test func resultControlsFindOnlyTheChangedAdvancedPanels() {
        let before = AdjustmentParameters()
        var after = before
        after.curves = ["green": [[0, 0], [0.5, 0.54], [1, 1]]]
        after.hsl = ["blue": ["s": 0.2]]
        after.sharpenRadius = 1.8
        after.crop = [0.1, 0.1, 0.6, 0.6]
        #expect(ToneControlDestination.changed(from: before, to: after) == [.curves, .hsl, .sharpen])
        #expect(ToneControlDestination.curves.group == "light")
        #expect(ToneControlDestination.hsl.group == "color")
        #expect(ToneControlDestination.sharpen.group == "texture")
        after.skinMatch = SkinReferenceAdjustment(aShift: 3, bShift: 2, strength: 0.7)
        #expect(ToneControlDestination.changed(from: before, to: after) == [.curves, .hsl, .sharpen, .skinReference])
    }

    @Test func skinReferenceStaysLocalAndExplainsMissingReference() async throws {
        let store = WorkspaceStore()
        store.providers = [AssistantProvider(id: "claude", title: "Claude Code", available: true)]
        store.assistantProvider = "claude"
        store.visionConsents.insert("claude")
        #expect(store.assistantReady && store.visionEnabled)
        let source = ImportedPhoto(id: "one", path: "/portrait.jpg", name: "portrait.jpg", thumbnail: "",
                                   original: "", width: 1200, height: 1800, similarTo: nil)
        store.photos = [PhotoRecord(imported: source, assetID: source.id)]
        store.currentID = source.id
        store.chatDraft = "照参考图调肤色，背景不动"
        store.sendChat()
        await store.assistantTask?.value
        store.previewTask?.cancel()
        let reply = try #require(store.chatMessages.last)
        #expect(reply.text.contains("请先添加参考图"))
        #expect(reply.affectedPhotos.isEmpty)
        #expect(store.current?.parameters.skinMatch == nil && store.undoChanges.isEmpty)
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
        let result = try #require(store.chatMessages.last)
        #expect(store.toneControls(for: result) == [.light])
        store.openToneControl(.light)
        #expect(store.inspectorTab == "adjust" && !store.grid)
        #expect(store.toneControlFocus?.photoID == store.photos[0].id && store.toneControlFocus?.destination == .light)
        #expect(store.undoChanges.last?.label == "本机调色")
        store.undo()
        store.previewTask?.cancel()
        #expect(store.current?.parameters == original)
        let undone = try #require(store.chatMessages.last)
        #expect(store.toneControls(for: undone).isEmpty)
    }
}
