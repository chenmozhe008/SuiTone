import AppKit
import SwiftUI
import WebKit

/// 网页登录存在哪。测试里换成内存，不碰真实钥匙串。
struct LoginVault {
    var load: () -> String?
    var save: (String?) -> Void
    static let keychain = LoginVault(load: { Keychain.read(account) }, save: { Keychain.save($0 ?? "", for: account) })
    private static let account = "web-import.cookies"
}

/// 从网页导入：在内置浏览器里登录任意照片平台，点平台自己的下载，文件自动进当前图集。
/// 只接收下载的文件，不读取网页内容，也不替用户操作平台。
@MainActor
final class WebImportController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKHTTPCookieStoreObserver {
    static let lastAddressKey = "webImportAddress"
    static let defaultAddress = "https://work.pailixiang.com/workpanel"

    let webView: WKWebView
    @Published var address = UserDefaults.standard.string(forKey: lastAddressKey) ?? defaultAddress
    @Published var downloading = 0
    @Published var finished = 0
    @Published var skipped = 0
    @Published var pageTitle = ""
    @Published var loading = false
    @Published var savedText: URL?
    private var observers: [NSKeyValueObservation] = []
    private(set) var folder: URL?
    private var destinations: [ObjectIdentifier: URL] = [:]
    private let root: URL
    private let received: ([String]) -> Void

    private let vault: LoginVault
    private let store: WKWebsiteDataStore
    private var restored = false
    private var saveTask: Task<Void, Never>?

    init(root: URL = WebImportController.defaultRoot, store: WKWebsiteDataStore = .default(), vault: LoginVault = .keychain,
         received: @escaping ([String]) -> Void) {
        self.root = root
        self.received = received
        self.vault = vault
        self.store = store
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        store.httpCookieStore.add(self)
        // 不带 Safari 标识时有些平台会当成不支持的浏览器。
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // 单页应用登录成功后只改地址不刷新，要盯着地址和标题，否则看不出已经进去了。
        observers = [
            webView.observe(\.url) { [weak self] view, _ in MainActor.assumeIsolated { if let url = view.url?.absoluteString { self?.address = url } } },
            webView.observe(\.title) { [weak self] view, _ in MainActor.assumeIsolated { self?.pageTitle = view.title ?? "" } },
            webView.observe(\.isLoading) { [weak self] view, _ in MainActor.assumeIsolated { self?.loading = view.isLoading } },
        ]
    }

    /// 地址里还带 login 或 signin，就是还没登录。只用来提示，不判断账号。
    nonisolated static func looksLikeLogin(_ address: String) -> Bool {
        let path = URL(string: address)?.path.lowercased() ?? address.lowercased()
        return path.contains("login") || path.contains("signin") || path.contains("passport")
    }

    /// 平台的批量下载是连点隐藏链接；当作跳转的话后一个会打断前一个，所以照片和压缩包直接走独立下载。
    nonisolated static func isDownloadableFile(_ url: URL?) -> Bool {
        guard let ext = url?.pathExtension.lowercased(), !ext.isEmpty else { return false }
        return ext == "zip" || WorkspaceStore.autoImportExtensions.contains(ext)
    }

    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("随心 AI 修图导入")
    }

    func open() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http" else { return }
        address = text
        UserDefaults.standard.set(text, forKey: Self.lastAddressKey)
        Task {
            await restoreLogin()
            webView.load(URLRequest(url: url))
        }
    }

    /// 只读：把当前页面文字存成文件，方便对照平台的说明。
    func savePageText() async {
        guard let text = try? await webView.evaluateJavaScript("document.body.innerText") as? String else { return }
        let folder = root.appendingPathComponent("页面文字")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = (pageTitle.isEmpty ? "页面" : pageTitle).replacingOccurrences(of: "/", with: "_") + ".txt"
        let target = Self.uniqueDestination(in: folder, suggested: name)
        do {
            try (address + "\n\n" + text).write(to: target, atomically: true, encoding: .utf8)
            savedText = target
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch { skipped += 1 }
    }

    // MARK: 登录保留

    /// 很多平台（包括拍立享）的登录凭证是会话 Cookie，App 一退就没了。这里连同它一起存进钥匙串，下次启动放回去。
    private func restoreLogin() async {
        guard !restored else { return }
        restored = true
        for cookie in Self.decodeCookies(vault.load()) { await store.httpCookieStore.setCookie(cookie) }
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in self?.scheduleSave() }
    }

    private func scheduleSave() {
        guard restored else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.vault.save(Self.encodeCookies(await self.store.httpCookieStore.allCookies()))
        }
    }

    /// 退出当前账号，让别人登录：网页数据和存下的登录一起清掉。
    func logOut() async {
        saveTask?.cancel()
        vault.save(nil)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        restored = true
        // 回到这个平台的首页，由它自己转到登录页。
        if let current = URL(string: address), let scheme = current.scheme, let host = current.host {
            address = scheme + "://" + host + (current.port.map { ":\($0)" } ?? "") + "/"
        }
        open()
    }

    nonisolated static func encodeCookies(_ cookies: [HTTPCookie]) -> String? {
        let items = cookies.compactMap { cookie -> [String: Any]? in
            guard let properties = cookie.properties else { return nil }
            return Dictionary(uniqueKeysWithValues: properties.map { ($0.key.rawValue, $0.value) })
        }
        guard !items.isEmpty, let data = try? PropertyListSerialization.data(fromPropertyList: items, format: .binary, options: 0) else { return nil }
        return data.base64EncodedString()
    }

    nonisolated static func decodeCookies(_ text: String?) -> [HTTPCookie] {
        guard let text, let data = Data(base64Encoded: text),
              let items = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: item.map { (HTTPCookiePropertyKey($0.key), $0.value) }))
        }
    }

    // MARK: 文件

    /// 同名不覆盖，后面加序号。
    nonisolated static func uniqueDestination(in folder: URL, suggested: String) -> URL {
        let safe = (suggested as NSString).lastPathComponent
        let name = safe.isEmpty || safe == "/" ? "photo.jpg" : safe
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name), index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    /// 下载到的是照片就直接用，是 zip 就解到同名文件夹再找照片。其他文件不进图集。
    nonisolated static func photos(from file: URL) -> [String] {
        let ext = file.pathExtension.lowercased()
        if WorkspaceStore.autoImportExtensions.contains(ext) { return [file.path] }
        guard ext == "zip" else { return [] }
        let target = uniqueDestination(in: file.deletingLastPathComponent(), suggested: file.deletingPathExtension().lastPathComponent)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, target.path]
        guard (try? unzip.run()) != nil else { return [] }
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0, let items = FileManager.default.enumerator(at: target, includingPropertiesForKeys: nil) else { return [] }
        return items.compactMap { $0 as? URL }
            .filter { WorkspaceStore.autoImportExtensions.contains($0.pathExtension.lowercased()) && !$0.path.contains("__MACOSX") }
            .map(\.path).sorted()
    }

    private func sessionFolder() throws -> URL {
        if let folder { return folder }
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let created = root.appendingPathComponent(formatter.string(from: Date()))
        try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        folder = created
        return created
    }

    // MARK: 浏览器

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return .download }
        if action.targetFrame?.isMainFrame != false, Self.isDownloadableFile(action.request.url) {
            webView.startDownload(using: action.request) { [weak self] download in self?.start(download) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let attachment = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        return attachment || !response.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { start(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { start(download) }

    private func start(_ download: WKDownload) {
        download.delegate = self
        downloading += 1
    }

    /// 平台在新窗口打开的页面（包括下载链接）留在同一个窗口。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        let alert = NSAlert(); alert.messageText = message; alert.runModal()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert(); alert.messageText = message
        alert.addButton(withTitle: "确定"); alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let folder = try? sessionFolder() else { downloading -= 1; return nil }
        let destination = Self.uniqueDestination(in: folder, suggested: suggestedFilename)
        destinations[ObjectIdentifier(download)] = destination
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloading -= 1
        guard let file = destinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        Task {
            let paths = await Task.detached { Self.photos(from: file) }.value
            if paths.isEmpty { skipped += 1 } else { finished += paths.count; received(paths) }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloading -= 1
        destinations.removeValue(forKey: ObjectIdentifier(download))
        skipped += 1
    }
}

private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct WebImportSheet: View {
    @ObservedObject var controller: WebImportController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { controller.webView.goBack() } label: { Image(systemName: "chevron.left") }.help("后退")
                Button { controller.webView.reload() } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
                TextField("照片平台的网址", text: $controller.address).textFieldStyle(.roundedBorder).onSubmit { controller.open() }
                Button("打开") { controller.open() }
                Button("退出登录") { Task { await controller.logOut() } }.help("退出当前账号，换别的账号登录")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                    .help("关掉窗口后下载继续，登录也保留")
            }.padding(12)
            Divider()
            WebViewHost(webView: controller.webView)
            Divider()
            HStack(spacing: 10) {
                if controller.downloading > 0 || controller.loading { ProgressView().controlSize(.small) }
                Text(pageText).font(.callout.weight(.medium)).lineLimit(1)
                if !statusText.isEmpty { Text(statusText).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                Button("存页面文字") { Task { await controller.savePageText() } }
                    .help("把当前页面的全部文字存成文本文件，只读取，不操作网页")
                if let folder = controller.folder {
                    Button("显示文件") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
            }.padding(.horizontal, 14).frame(height: 40)
        }
        .frame(minWidth: 1000, minHeight: 640)
        .onAppear { if controller.webView.url == nil { controller.open() } }
    }

    private var pageText: String {
        if controller.loading { return "正在打开…" }
        if controller.webView.url == nil { return "" }
        if WebImportController.looksLikeLogin(controller.address) { return "请在上方登录" }
        return controller.pageTitle.isEmpty ? "已打开" : "当前页面：\(controller.pageTitle)"
    }

    private var statusText: String {
        var parts: [String] = []
        if controller.downloading > 0 { parts.append("正在下载 \(controller.downloading) 个") }
        if controller.finished > 0 { parts.append("已加入图集 \(controller.finished) 张") }
        if controller.skipped > 0 { parts.append("\(controller.skipped) 个文件不是照片或下载失败") }
        if parts.isEmpty, !WebImportController.looksLikeLogin(controller.address) { return "点平台自己的下载，照片会自动加入当前图集" }
        return parts.joined(separator: "，")
    }
}
