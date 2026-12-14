import AppKit
import Foundation
import Testing
@testable import PhotoEdit

/// 走真实引擎：匹配曝光、按预设导出、自动导入一条龙。
@MainActor @Suite struct BatchEngineIntegrationTests {
    private var engineRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func photo(_ url: URL, gray: CGFloat, size: NSSize = NSSize(width: 64, height: 48)) throws {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedWhite: gray, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
        NSColor(calibratedWhite: gray * 0.6, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 64, height: 16).fill()
        image.unlockFocus()
        let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try data.write(to: url)
    }

    private func makeStore(_ folder: URL) -> WorkspaceStore {
        let store = WorkspaceStore(engine: EngineClient(root: engineRoot))
        store.libraryDirectory = folder.appendingPathComponent("catalog")
        store.exportFolder = folder.appendingPathComponent("out").path
        return store
    }

    private func waitUntil(_ seconds: Double = 60, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !condition() { try? await Task.sleep(for: .milliseconds(200)) }
    }

    private func fixtureFolder() throws -> URL {
        let folder = engineRoot.appendingPathComponent("tmp/batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("out"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("watch"), withIntermediateDirectories: true)
        return folder
    }

    @Test func draggingShowsAFrameBeforeTheEditEnds() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("drag.png")
        try photo(source, gray: 0.4, size: NSSize(width: 1600, height: 1066))
        let store = makeStore(folder)
        store.importURLs([source])
        await waitUntil { store.current?.previewPath != nil && store.previewTask == nil }
        let original = try #require(store.current?.previewPath)
        func pixelWidth(_ path: String) throws -> Int {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            return try #require(NSBitmapImageRep(data: data)?.pixelsWide)
        }
        let originalWidth = try pixelWidth(original)
        try #require(originalWidth > 1080)
        store.beginEditing("曝光")
        store.update { $0.exposure = 0.3 }
        await waitUntil { store.current?.previewPath != original }
        let during = try #require(store.current?.previewPath)
        #expect(store.editingOrigin != nil && store.undoChanges.isEmpty)
        #expect(try pixelWidth(during) == 1080)
        store.update { $0.exposure = 0.46 }
        store.finishEditing()
        await waitUntil { store.previewTask == nil }
        let final = try #require(store.current?.previewPath)
        #expect(try pixelWidth(final) == originalWidth)
        #expect(store.current?.parameters.exposure == 0.46 && store.undoChanges.count == 1)
    }

    @Test func editingAndMarkingStayInTheNewAlbumWhenImportIsStopped() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inputs = (0..<40).map { folder.appendingPathComponent(String(format: "%02d.png", $0)) }
        try photo(inputs[0], gray: 0.4, size: NSSize(width: 720, height: 480))
        for next in inputs.dropFirst() { try FileManager.default.copyItem(at: inputs[0], to: next) }
        let store = makeStore(folder)
        store.importURLs(inputs)
        let deadline = Date().addingTimeInterval(45)
        while store.currentAlbumID == nil && store.importTask != nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let album = try #require(store.currentAlbumID)
        let current = try #require(store.current)
        try #require(store.importing && store.photos.count < inputs.count)
        #expect(!store.toneControlsBlocked && store.controlsBlocked)
        #expect(!store.canSendChat("把样张色调套到整个图集"))
        #expect(store.canSendChat("阴影提一点"))
        store.mark(picked: true, excluded: false)
        store.change("曝光") { $0.exposure = 0.4 }
        store.undo()
        #expect(store.current?.parameters.exposure == 0)
        store.redo()
        store.chatDraft = "阴影提一点"
        store.sendChat()
        store.stopBatch()
        await store.importTask?.value
        await store.assistantTask?.value
        #expect(store.currentAlbumID == album && store.currentID == current.id)
        #expect(store.current?.starred == true && store.current?.parameters.exposure == 0.4)
        #expect((store.current?.parameters.shadows ?? 0) > 0)
        #expect(store.currentAlbum?.chat.contains { $0.text == "阴影提一点" } == true)
        #expect(store.currentAlbum?.photos.count == store.photos.count && store.photos.count < inputs.count)
        #expect(store.currentAlbum?.steps.count == 2)
    }

    @Test func matchExposureThenExportWithPresetOptions() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bright = folder.appendingPathComponent("bright.png"), dark = folder.appendingPathComponent("dark.png")
        try photo(bright, gray: 0.7); try photo(dark, gray: 0.25)
        let store = makeStore(folder)
        store.importURLs([bright, dark])
        await waitUntil { store.photos.count == 2 && !store.importing }
        store.currentID = store.photos[0].id
        store.selectedIDs = Set(store.photos.map(\.id))
        store.matchExposure()
        await waitUntil { !store.batchWorking && store.photos[1].parameters.exposure != 0 }
        #expect(store.error == nil)
        #expect(store.photos[1].parameters.exposure > 0.1)
        #expect(store.canUndo)

        var options = ExportOptions()
        options.format = "jpeg"; options.longEdge = 32; options.quality = 80
        options.rename = ExportRename(text: "成片", start: 1); options.subfolder = "批次"
        await store.performExport(items: store.photos, options: options)
        #expect(store.error == nil)
        let exported = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("out/批次").path).sorted()
        #expect(exported == ["成片-0001.jpg", "成片-0002.jpg"])
        let data = try Data(contentsOf: folder.appendingPathComponent("out/批次/成片-0001.jpg"))
        #expect(NSBitmapImageRep(data: data)?.pixelsWide == 32)
    }

    @Test func retryExportKeepsTheOriginalFolderAndNumberingAfterPartialFailure() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inputs = ["first", "missing", "last"].map { folder.appendingPathComponent($0 + ".png") }
        for (index, input) in inputs.enumerated() { try photo(input, gray: 0.3 + CGFloat(index) * 0.2) }
        let store = makeStore(folder)
        store.importURLs(inputs)
        await waitUntil { store.photos.count == inputs.count && !store.importing }
        try #require(store.photos.count == inputs.count)
        let withheld = folder.appendingPathComponent("withheld.png")
        try FileManager.default.moveItem(at: inputs[1], to: withheld)
        var options = ExportOptions()
        options.longEdge = 32
        options.rename = ExportRename(text: "交付", start: 7)
        let completed = await store.performExport(items: store.photos, options: options, trackFailures: true)
        #expect(completed.map { URL(fileURLWithPath: $0).lastPathComponent } == ["交付-0007.jpg", "交付-0009.jpg"])
        let firstReport = try #require(store.exportFailureReport)
        #expect(firstReport.issues.map(\.failure.name) == ["missing.png"])
        #expect(firstReport.issues.first?.job.index == 1)
        #expect(firstReport.issues.first?.failure.error.contains("找不到原片「missing.png」") == true)
        let before = try completed.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }

        let stillMissing = await store.retryFailedExport()
        #expect(stillMissing.isEmpty)
        #expect(store.exportFailureReport?.issues.first?.job.index == 1)
        try FileManager.default.moveItem(at: withheld, to: inputs[1])

        let originalDestination = URL(fileURLWithPath: firstReport.directory)
        let movedDestination = folder.appendingPathComponent("unavailable-export")
        try FileManager.default.moveItem(at: originalDestination, to: movedDestination)
        #expect(await store.retryFailedExport().isEmpty)
        #expect(store.status == "导出失败")
        #expect(store.exportFailureReport?.directory == firstReport.directory)
        try FileManager.default.moveItem(at: movedDestination, to: originalDestination)

        store.exportFolder = folder.appendingPathComponent("watch").path
        let retried = await store.retryFailedExport()
        #expect(retried == [firstReport.directory + "/交付-0008.jpg"])
        #expect(store.exportFailureReport == nil)
        #expect(store.lastExport == firstReport.directory)
        #expect(try completed.map { try Data(contentsOf: URL(fileURLWithPath: $0)) } == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: firstReport.directory).sorted()
            == ["交付-0007.jpg", "交付-0008.jpg", "交付-0009.jpg"])
    }

    @Test func autoImportPicksUpOnlyNewFinishedFilesAndExportsThem() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let watch = folder.appendingPathComponent("watch")
        try photo(watch.appendingPathComponent("existing.png"), gray: 0.5)
        let store = makeStore(folder)
        var settings = AutoImportSettings()
        var parameters = AdjustmentParameters(); parameters.contrast = 0.3
        let style = MyStyle(name: "监听风格", parameters: parameters)
        store.myStyles = [style]
        defer { store.myStyles = [] }
        settings.enabled = true; settings.folder = watch.path; settings.style = .mine(style.id)
        settings.autoExport = true; settings.exportPreset = "compressed-jpeg"
        store.updateAutoImport(settings)
        defer { store.stopAutoImport() }
        try await Task.sleep(for: .seconds(1))
        try photo(watch.appendingPathComponent("new.png"), gray: 0.4)
        await waitUntil { store.autoImportCount == 1 && !store.busy && store.lastExport != nil }
        #expect(store.photos.map(\.imported.name) == ["new.png"])
        #expect(store.photos.first?.lookName == "监听风格" && store.photos.first?.parameters.contrast == 0.3)
        let out = FileManager.default.enumerator(atPath: folder.appendingPathComponent("out").path)?.compactMap { $0 as? String } ?? []
        #expect(out.contains { $0.hasSuffix("new.jpg") })
        store.stopAutoImport()
        #expect(!store.autoImport.enabled && store.autoImportTask == nil)
    }

    @Test func importAppliesTheChosenStyleToNewPhotosOnly() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.png"), second = folder.appendingPathComponent("second.png")
        try photo(first, gray: 0.5); try photo(second, gray: 0.6)
        let store = makeStore(folder)
        store.importURLs([first])
        await waitUntil { store.photos.count == 1 && !store.importing }
        var parameters = AdjustmentParameters(); parameters.contrast = 0.3
        let style = MyStyle(name: "测试风格", parameters: parameters)
        store.myStyles = [style]
        defer { store.myStyles = [] }
        store.importURLs([second], style: .mine(style.id))
        await waitUntil { store.photos.count == 2 && store.photos[1].lookName == "测试风格" && !store.batchWorking }
        #expect(store.error == nil)
        #expect(store.photos[0].lookName == "原图")
        #expect(store.photos[1].parameters.contrast == 0.3)
    }

    @Test func cullAnalysisAndSmartCropRunAgainstTheEngine() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.png"), second = folder.appendingPathComponent("b.png")
        try photo(first, gray: 0.5); try photo(second, gray: 0.5)
        let store = makeStore(folder)
        store.importURLs([first, second])
        await waitUntil { store.photos.count == 2 && !store.importing }
        await store.analyzeForCulling()
        #expect(store.cullMetrics.count == 2 && store.cullFailed.isEmpty)
        #expect(store.cullProgress == 2)
        store.currentID = store.photos[0].id
        store.selectedIDs = Set(store.photos.map(\.id))
        store.applySmartCrop(ratio: 1)
        await waitUntil { !store.batchWorking && store.photos[1].parameters.crop != nil }
        #expect(store.error == nil)
        let crop = try #require(store.photos[1].parameters.crop)
        #expect(abs(crop[2] * Double(store.photos[1].imported.width) - crop[3] * Double(store.photos[1].imported.height)) < 1)
    }

    /// 真的跑一遍浏览器：登录后的页内跳转要能看出来；连点多个下载链接一张都不能丢（拍立享批量下载就是这样）。
    @Test func webImportTracksPageChangesAndKeepsEveryRapidDownload() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = folder.appendingPathComponent("site/login")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let root = folder.appendingPathComponent("site")
        for (index, name) in ["a", "b", "c", "d"].enumerated() { try photo(root.appendingPathComponent(name + ".png"), gray: 0.3 + Double(index) * 0.1) }
        try """
        <title>登录</title><script>
        function grab(n){let a=document.createElement('a');a.href='/'+n+'.png';document.body.appendChild(a);a.click();a.remove()}
        </script>
        """.write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let port = Int.random(in: 42000...48000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", root.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }
        try await Task.sleep(for: .seconds(1))
        let store = makeStore(folder)
        // 集成测试只用独立的会话，不读真实网页登录或弹钥匙串授权。
        let previousAddress = UserDefaults.standard.object(forKey: WebImportController.lastAddressKey)
        defer { UserDefaults.standard.set(previousAddress, forKey: WebImportController.lastAddressKey) }
        let controller = WebImportController(
            root: folder.appendingPathComponent("downloads"),
            store: .nonPersistent(),
            vault: LoginVault(load: { nil }, save: { _ in })
        ) { store.importDownloaded($0) }
        controller.address = "http://127.0.0.1:\(port)/login/"
        controller.open()
        var ready = false
        for _ in 0..<75 where !ready {
            try await Task.sleep(for: .milliseconds(200))
            ready = (try? await controller.webView.evaluateJavaScript("typeof grab == 'function'")) as? Bool ?? false
        }
        try #require(ready, "独立测试网页没有载入")
        #expect(WebImportController.looksLikeLogin(controller.address))
        // 单页应用的登录成功：地址和标题变了，页面不刷新。
        _ = try await controller.webView.evaluateJavaScript("history.replaceState({},'','/workpanel');document.title='工作面板';1")
        await waitUntil(5) { controller.pageTitle == "工作面板" && controller.address.hasSuffix("/workpanel") }
        #expect(controller.pageTitle == "工作面板")
        #expect(!WebImportController.looksLikeLogin(controller.address))
        _ = try await controller.webView.evaluateJavaScript("['a','b','c','d'].forEach(grab);1")
        await waitUntil { store.photos.count == 4 }
        #expect(Set(store.photos.map(\.imported.name)) == ["a.png", "b.png", "c.png", "d.png"])
        #expect(controller.finished == 4 && controller.skipped == 0)
        #expect(controller.webView.url?.path == "/workpanel")
    }

    /// 拍立享的登录是会话 Cookie。模拟退出 App：换一个全新的浏览器存储，登录要还在；退出登录后要真的没了。
    @Test func webLoginSurvivesARestartAndLogOutClearsIt() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = folder.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try "<title>页</title>".write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let port = Int.random(in: 42000...48000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", site.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }
        try await Task.sleep(for: .seconds(1))
        final class Box { var text: String? }
        let box = Box()
        let vault = LoginVault(load: { box.text }, save: { box.text = $0 })
        let url = "http://127.0.0.1:\(port)/"
        func browser() -> WebImportController {
            let c = WebImportController(root: folder, store: .nonPersistent(), vault: vault) { _ in }
            c.address = url
            return c
        }
        func cookie(_ c: WebImportController) async throws -> String {
            var loaded = false
            for _ in 0..<75 where !loaded {
                try await Task.sleep(for: .milliseconds(200))
                loaded = c.webView.url != nil && !c.webView.isLoading
            }
            return try await c.webView.evaluateJavaScript("document.cookie") as? String ?? ""
        }
        let first = browser()
        first.open()
        #expect(try await cookie(first) == "")
        _ = try await first.webView.evaluateJavaScript("document.cookie='plx_usr_001=token123;path=/';1")
        await waitUntil(5) { box.text != nil }
        #expect(box.text != nil)
        let second = browser()
        second.open()
        #expect(try await cookie(second).contains("plx_usr_001=token123"))
        await second.logOut()
        #expect(box.text == nil)
        #expect(second.address == url)
        #expect(try await !cookie(second).contains("plx_usr_001"))
        UserDefaults.standard.removeObject(forKey: WebImportController.lastAddressKey)
    }

    /// 对接平台修图助手的整条线：下载文件夹进新图，修好的图同名出现在上传文件夹第一层。
    @Test func downloadFolderToUploadFolderKeepsNamesAtTheFirstLevel() async throws {
        let folder = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let down = folder.appendingPathComponent("watch"), up = folder.appendingPathComponent("out")
        let group = down.appendingPathComponent("摄影师A")
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        try photo(down.appendingPathComponent("old.png"), gray: 0.5)
        let store = makeStore(folder)
        var parameters = AdjustmentParameters(); parameters.contrast = 0.3
        let style = MyStyle(name: "活动风格", parameters: parameters)
        store.myStyles = [style]
        defer { store.myStyles = [] }
        var settings = AutoImportSettings()
        settings.enabled = true; settings.folder = down.path; settings.style = .mine(style.id)
        settings.autoExport = true; settings.exportPreset = "upload"; settings.includeExisting = true
        store.updateAutoImport(settings)
        defer { store.stopAutoImport() }
        try await Task.sleep(for: .seconds(1))
        try photo(group.appendingPathComponent("new.png"), gray: 0.4)
        await waitUntil { store.autoImportCount == 2 && !store.busy && !store.batchWorking && FileManager.default.fileExists(atPath: up.appendingPathComponent("new.jpg").path) }
        let names = try FileManager.default.contentsOfDirectory(atPath: up.path).sorted()
        #expect(names == ["new.jpg", "old.jpg"])
    }
}
