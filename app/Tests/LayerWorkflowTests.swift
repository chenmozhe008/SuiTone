import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct LayerWorkflowTests {
    private func fixture() -> WorkspaceStore {
        let store = WorkspaceStore()
        let imported = ImportedPhoto(id: "first", path: "/fixture.png", name: "fixture.png", thumbnail: "/thumb.png",
                                     original: "/source.png", width: 1200, height: 800, similarTo: nil)
        store.photos = [PhotoRecord(imported: imported, assetID: "first")]
        store.currentID = "first"
        return store
    }

    @Test func requestsOpenDraftWithoutSendingOrReplacingInspector() {
        let store = fixture()
        #expect(store.inspectorTab == "chat")
        store.chatDraft = "把背景换成秋日森林"
        store.sendChat()
        #expect(store.aiDraft == "把背景换成秋日森林")
        #expect(store.floatingEditOpen && !store.floatingEditLayers && store.inspectorTab == "chat")
        #expect(store.generationTask == nil && store.layerTask == nil)
        store.inspectorTab = "adjust"
        store.beginFloatingSelection()
        #expect(store.repairEnabled && store.selectionForAI && store.inspectorTab == "adjust")
        store.endFloatingSelection()
        #expect(!store.repairEnabled && store.inspectorTab == "adjust")
        store.chatDraft = "帮我分层"
        store.sendChat()
        #expect(store.floatingEditLayers && store.inspectorTab == "adjust" && store.layerTask == nil)
        #expect(store.current?.operations.isEmpty == true)
        store.activate(nil)
        #expect(store.aiDraft.isEmpty && !store.floatingEditOpen && store.scopedLayerID == nil)
        #expect(ImageEditIntent.parse("只给建议，不要换背景") == nil)
        #expect(ImageEditIntent.parse("How to replace the background?") == nil)
    }

    @Test func geometryToneAndLegacyRestore() throws {
        let old = try JSONDecoder().decode(RemovalOperation.self, from: Data(#"{"box":[0,0,1,1],"generated":"/test.png"}"#.utf8))
        #expect(old.layerRecipe == nil)
        var layer = EditableLayer(name: "主体层", path: "/a.png", isBackground: false)
        layer.bounds = [0.2, 0.2, 0.6, 0.8]; layer.scale = 1.5
        layer.move(dx: 0.1, dy: 0)
        #expect(abs(layer.rect.midX - 0.5) < 0.0001 && abs(layer.rect.midY - 0.5) < 0.0001)
        layer.move(dx: 4, dy: -4)
        #expect(layer.rect.minX < 1 && layer.rect.maxY > 0)
        #expect(layer.params.applying("只把主体提亮一点", name: layer.name)?.exposure == 0.25)
        #expect(layer.params.applying("只给建议，不要提亮", name: layer.name) == nil)
        #expect(layer.params.applying("also change all photos", name: layer.name) == nil)
        #expect(!LayerRecipe(paths: ["/outside.png"]).canDisplay)
    }

    @Test func layerHistoryUndoRedoRestoresPriorTransform() throws {
        let store = fixture()
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SuiTone/generated")
        let paths = ["a.png", "b.png"].map { root.appendingPathComponent($0).path }
        var recipe = LayerRecipe(paths: paths)
        let original = try #require(store.current?.snapshot)
        store.photos[0].operations.append(RemovalOperation(box: [0,0,1,1], generated: paths[0], layerRecipe: recipe))
        store.recordChange("分层", before: ["first": original])
        let split = try #require(store.current?.snapshot)
        recipe.layers[1].move(dx: 0.2, dy: 0)
        store.photos[0].operations.append(RemovalOperation(box: [0,0,1,1], generated: paths[1], layerRecipe: recipe))
        store.recordChange("移动", before: ["first": split])
        let payload = try JSONEncoder().encode(store.photos[0].operations)
        #expect(try JSONDecoder().decode([RemovalOperation].self, from: payload).last?.layerRecipe == recipe)
        store.undo(); store.previewTask?.cancel()
        #expect(store.layerRecipe?.layers[1].x == 0)
        store.undo(); store.previewTask?.cancel()
        #expect(store.layerRecipe == nil)
        store.redo(); store.previewTask?.cancel()
        store.redo(); store.previewTask?.cancel()
        #expect(store.layerRecipe == recipe)
    }

    @Test func publicFixtureOfflineSplitMoveScopeUndoExport() async throws {
        guard let sample = ProcessInfo.processInfo.environment["SUITONE_PHASE1_PUBLIC"] else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let lib = root.appendingPathComponent("tmp/layer-test-\(UUID())")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lib) }
        let source = URL(fileURLWithPath: sample)
        let original = try Data(contentsOf: source)
        let store = WorkspaceStore(engine: EngineClient(root: root))
        store.libraryDirectory = lib; store.exportFolder = lib.path
        store.importURLs([source]); await store.importTask?.value
        let photo = try #require(store.current)
        store.openFloatingEdit(); store.floatingEditLayers = true
        store.splitLocally(); await store.layerTask?.value
        let split = try #require(store.layerRecipe, "\(store.layerError ?? "分层未完成")")
        #expect(split.layers.count == 2)
        let fg = split.layers[1]
        let bgURL = URL(fileURLWithPath: split.layers[0].path)
        let background = try Data(contentsOf: bgURL)
        store.editLayer(fg.id, title: "移动") { $0.move(dx: 0.12, dy: 0) }
        await store.layerTask?.value
        #expect(store.layerRecipe?.layers[1].x == 0.12)
        let moved = try #require(store.current?.snapshot)
        store.setLayerScope(fg)
        store.chatDraft = "暖一点"; store.sendChat(); await store.layerTask?.value
        #expect(store.layerRecipe?.layers[1].params.temperature == 0.1)
        #expect(store.layerRecipe?.layers[0] == split.layers[0])
        #expect(try Data(contentsOf: bgURL) == background)
        #expect(store.current?.parameters == AdjustmentParameters())
        let toned = try #require(store.current?.snapshot)
        store.undo(); store.previewTask?.cancel()
        #expect(store.current?.snapshot == moved)
        store.redo(); store.previewTask?.cancel()
        #expect(store.current?.snapshot == toned)
        if store.scopedLayer == nil { store.setLayerScope(fg) }
        var slider = try #require(store.scopedLayer?.params)
        slider.exposure = 0.25
        store.applyLayerTone(slider, to: split.layers[0].id)
        #expect(store.layerTask == nil)
        store.applyLayerTone(slider, to: fg.id)
        await store.layerTask?.value
        #expect(store.layerRecipe?.layers[1].params == slider)
        #expect(store.layerRecipe?.layers[0] == split.layers[0])
        #expect(try Data(contentsOf: bgURL) == background)
        #expect(store.current?.parameters == AdjustmentParameters())
        store.exitLayerScope()
        store.applyLayerTone(LayerTone(), to: fg.id)
        #expect(store.layerTask == nil)
        store.flipLocalShadow(); await store.layerTask?.value
        #expect(store.layerRecipe?.shadow == true)
        let final = try #require(store.current)
        let files = await store.performExport(items: [final], options: ExportOptions())
        #expect(files.count == 1)
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0) })
        #expect(try Data(contentsOf: source) == original)
        #expect(store.photoVersions.count == 6)
        let exported = try Data(contentsOf: URL(fileURLWithPath: try #require(files.first)))
        #expect(exported.starts(with: [0xff, 0xd8, 0xff]))
        store.flushLibrary()
        let reopened = WorkspaceStore(engine: EngineClient(root: root))
        reopened.libraryDirectory = lib
        reopened.loadLibrary()
        let savedAlbum = try #require(reopened.albums.first)
        reopened.openAlbum(savedAlbum)
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, reopened.current?.previewPath == nil { try await Task.sleep(for: .milliseconds(150)) }
        #expect(reopened.current?.previewPath != nil)
        let saved = try #require(reopened.layerRecipe)
        #expect(saved == store.layerRecipe)
        #expect(saved.layers[1].params == slider)
        #expect(saved.shadow)
        #expect(try Data(contentsOf: bgURL) == background)
        #expect(try Data(contentsOf: source) == original)
        #expect(photo.assetID != final.assetID)
        #expect(store.layerError == nil)
    }
}
