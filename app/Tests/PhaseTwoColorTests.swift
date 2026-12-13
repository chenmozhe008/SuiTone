import AppKit
import SwiftUI
import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct PhaseTwoColorTests {
    @Test func versioningAndSnakeCaseRoundTrip() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(AdjustmentParameters.self, from: Data(#"{"temperature":0.35,"tint":-0.03}"#.utf8))
        #expect(old.whiteBalanceVersion == 1 && old.temperature == 0.35)
        #expect(!((try decoder.decode(AdjustmentParameters.self, from: Data("{}".utf8))).hasColorAdjustments))
        var current = AdjustmentParameters()
        #expect(current.whiteBalanceVersion == 2)
        current.colorDensity = 0.4; current.highlightRollOff = 0.33
        current.lutId = String(repeating: "a", count: 64); current.lutStrength = 0.6
        let settings = try EngineClient.object(current)
        #expect(settings["white_balance_version"] as? Int == 2)
        #expect(settings["lut_id"] as? String == current.lutId)
        #expect(settings["highlight_roll_off"] as? Double == 0.33)
        let transport = JSONDecoder()
        transport.keyDecodingStrategy = .convertFromSnakeCase
        let data = try JSONSerialization.data(withJSONObject: settings)
        #expect(try transport.decode(AdjustmentParameters.self, from: data) == current)
        for bad in [#"{"lutId":"../p.cube"}"#, #"{"whiteBalanceVersion":0}"#, #"{"lutStrength":2}"#] {
            #expect(throws: DecodingError.self) { try decoder.decode(AdjustmentParameters.self, from: Data(bad.utf8)) }
        }
    }

    @Test func syncOnlyRequestedGroupAndDoNotChangeGeometry() {
        var source = AdjustmentParameters()
        source.lutId = String(repeating: "3", count: 64); source.lutStrength = 0.4
        source.highlightRollOff = 0.41; source.colorDensity = 0.22; source.whiteBalanceVersion = 1
        source.hsl = ["red":["h":0.12]]
        source.curves = ["luma":[[0,0],[0.5,0.52],[1,1]]]
        source.crop = [0,0,0.3,0.4]
        var target = AdjustmentParameters()
        target.crop = [0,0,0.8,1]
        target.copy(.color, from: source)
        #expect(target.lutId == source.lutId && target.lutStrength == 0.4)
        #expect(target.whiteBalanceVersion == 1 && target.colorDensity == 0.22 && target.hsl == source.hsl)
        #expect(target.curves.isEmpty && target.highlightRollOff == 0)
        target.copy(.light, from: source)
        #expect(target.highlightRollOff == 0.41 && target.curves == source.curves)
        #expect(target.crop == [0,0,0.8,1])
    }

    @Test func staleImportDoesNotChangeAnotherPhotoOrLayer() async throws {
        let store = WorkspaceStore()
        let records = ["A","B"].map { id in
            PhotoRecord(imported: ImportedPhoto(id: id, path: "/"+id, name: id, thumbnail: "/thumb",
                original: "/source", width: 20, height: 20, similarTo: nil), assetID: id)
        }
        store.photos = records; store.currentID = "B"
        let table = LookupTable(id: String(repeating: "a", count: 64), name: "test", size: 2)
        #expect(throws: EngineError.self) { try store.applyLookupTable(table, expected: records[0]) }
        // 文件选择器返回前已切图：先验收快照，不能把新文件注册到错误会话。
        let unknownFile = URL(fileURLWithPath: "/not-for-import/bad.cube")
        do {
            _ = try await store.importLookupTable(unknownFile, expected: records[0])
            Issue.record("不应给另一张照片应用刚选择的 LUT")
        } catch {
            #expect(error.localizedDescription.contains("已变化"))
        }
        store.currentID = "A"; store.scopedLayerID = UUID()
        #expect(throws: EngineError.self) { try store.applyLookupTable(table, expected: records[0]) }
        store.scopedLayerID = nil
        store.photos[0].parameters.temperature = 0.3
        #expect(throws: EngineError.self) { try store.applyLookupTable(table, expected: records[0]) }
        #expect(store.photos.allSatisfy { $0.parameters.lutId.isEmpty })
        #expect(!store.canUndo)
    }

    /// 可选的公开照片验收：真实客户端和引擎生成缩略图，AppKit 只在内存绘制，不读取屏幕。
    @Test func publicPhotoStylesAndOffscreenAdjustments() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["SUITONE_PHASE1_PUBLIC"],
              let output = ProcessInfo.processInfo.environment["SUITONE_PHASE2_PROOFS"] else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let lib = root.appendingPathComponent("tmp/panel-test-\(UUID())")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lib) }
        let store = WorkspaceStore(engine: EngineClient(root: root))
        store.libraryDirectory = lib
        store.importURLs([URL(fileURLWithPath: fixture)]); await store.importTask?.value
        let first = try #require(store.current)
        struct Styles: Decodable { var styles: [StylePreset] }
        store.styles = (try await store.engine.get("styles") as Styles).styles
        #expect(store.styles.count >= 65)
        store.inspectorTab = "adjust"
        store.loadStyleTiles()
        await store.styleTileTask?.value
        let headline = store.styleHeadline(for: "recommended")
        #expect(headline.count == 6)
        #expect(store.currentStyleGuide != nil)
        #expect(Set(store.styleTiles.keys) == Set(headline))
        for family in ["portrait", "film", "event", "landscape", "still", "monochrome"] {
            let styles = store.styleOrder(for: family)
            #expect(!styles.isEmpty && styles.allSatisfy { $0.category == family })
        }
        func proof<Content: View>(_ view: Content, _ name: String, _ width: CGFloat, _ height: CGFloat) throws {
            let frame = CGRect(x: 0, y: 0, width: width, height: height)
            let host = NSHostingView(rootView: view.frame(width: width, height: height).preferredColorScheme(.dark))
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = frame
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: frame))
            host.cacheDisplay(in: frame, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name), options: .atomic)
        }
        try proof(InspectorView(store: store), "视图离屏-01-智能推荐.png", 332, 828)
        store.toneControlFocus = ToneControlFocus(photoID: first.id, destination: .color)
        try proof(InspectorView(store: store), "视图离屏-02-颜色.png", 300, 1120)
        store.toneControlFocus = ToneControlFocus(photoID: first.id, destination: .light)
        try proof(InspectorView(store: store), "视图离屏-03-光线.png", 332, 1150)
        let png = try #require(ExportPreset.builtins.first { $0.id == "png" })
        store.selectExportPreset(png); store.exportOptions.lut = true
        #expect(store.exportOptions.format == "png" && store.selectedExportPreset == png.id)
        store.exportFolder = ""
        try proof(ExportSheet(store: store), "视图离屏-04-导出.png", 860, 660)
        #expect(store.current?.parameters == first.parameters)
    }

    @Test func publicPhotoPersistentImportUndoExportAndReload() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["SUITONE_PHASE1_PUBLIC"],
              ProcessInfo.processInfo.environment["SUITONE_PHASE2_PROOFS"] != nil else { return }
        let source = URL(fileURLWithPath: fixture)
        let original = try Data(contentsOf: source)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let lib = root.appendingPathComponent("tmp/lut-test-\(UUID())")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lib) }
        let input = lib.appendingPathComponent("LUT-通道测试.cube")
        try Data("LUT_3D_SIZE 2\n0 0 0\n0 0 1\n0 1 0\n0 1 1\n1 0 0\n1 0 1\n1 1 0\n1 1 1\n".utf8).write(to: input)
        let store = WorkspaceStore(engine: EngineClient(root: root))
        store.libraryDirectory = lib; store.exportFolder = lib.path
        store.importURLs([source]); await store.importTask?.value
        let first = try #require(store.current)
        let saved = try await store.importLookupTable(input, expected: first)
        let after = try #require(store.current)
        #expect(after.parameters.lutId == saved.id)
        try FileManager.default.removeItem(at: input)
        store.undo(); store.previewTask?.cancel()
        #expect(store.current?.parameters == first.parameters)
        store.redo(); store.previewTask?.cancel()
        #expect(store.current?.parameters == after.parameters)
        store.change("外部 LUT 轻调") { p in
            p.lutStrength = 0.8; p.colorDensity = 0.21; p.highlightRollOff = 0.25; p.temperature = 0.1
        }
        let final = try #require(store.current)
        let personal = try #require(store.currentStyleParameters())
        #expect(personal.lutId == saved.id && personal.lutStrength == 0.8)
        var options = ExportOptions()
        options.lut = true; options.format = "png"
        let paths = await store.performExport(items: [final], options: options)
        let output = URL(fileURLWithPath: try #require(paths.first, "\(store.error ?? "导出未完成")"))
        #expect(output.pathExtension == "png")
        let cube = output.deletingPathExtension().appendingPathExtension("cube")
        #expect(try String(contentsOf: cube, encoding: .utf8).contains("LUT_3D_SIZE 33"))
        let exported = try Data(contentsOf: output)
        #expect(exported.starts(with: [0x89,0x50,0x4e,0x47]) && exported != original)
        store.flushLibrary()
        let reopened = WorkspaceStore(engine: EngineClient(root: root))
        reopened.libraryDirectory = lib
        reopened.loadLibrary()
        let persisted = try await reopened.savedLookupTables()
        #expect(persisted.contains(saved))
        reopened.openAlbum(try #require(reopened.albums.first))
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, reopened.current?.previewPath == nil { try await Task.sleep(for: .milliseconds(120)) }
        #expect(reopened.current?.previewPath != nil && reopened.current?.parameters == final.parameters)
        #expect(try Data(contentsOf: source) == original)
        #expect(reopened.error == nil)
    }
}
