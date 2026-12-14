import AppKit
import Foundation
import UniformTypeIdentifiers

/// 导入时套用的风格：内置风格、我的风格，或者不套用。
enum ImportStyle: Hashable, Codable {
    case none
    case builtin(String)
    case mine(UUID)
}

/// 自动导入设置。子文件夹也看（有的平台工具按摄影师分文件夹）。
struct AutoImportSettings: Codable, Equatable {
    var enabled = false
    var folder = ""
    var style = ImportStyle.none
    var autoExport = false
    var exportPreset = ExportPreset.builtins[0].id
    /// 开启时文件夹里已经有的照片也处理。默认不处理，避免开启一下就把旧照片全导一遍。
    var includeExisting = false

    enum CodingKeys: String, CodingKey { case enabled, folder, style, autoExport, exportPreset, includeExisting }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        style = try c.decodeIfPresent(ImportStyle.self, forKey: .style) ?? .none
        autoExport = try c.decodeIfPresent(Bool.self, forKey: .autoExport) ?? false
        exportPreset = try c.decodeIfPresent(String.self, forKey: .exportPreset) ?? ExportPreset.builtins[0].id
        includeExisting = try c.decodeIfPresent(Bool.self, forKey: .includeExisting) ?? false
    }
}

extension WorkspaceStore {
    static let autoImportKey = "autoImport"
    static let importStyleKey = "importStyle"

    static func savedAutoImport() -> AutoImportSettings {
        guard let data = UserDefaults.standard.data(forKey: autoImportKey),
              var settings = try? JSONDecoder().decode(AutoImportSettings.self, from: data) else { return AutoImportSettings() }
        // 重开 App 不自动继续监听：相机没连着时，用户不一定记得它还开着。
        settings.enabled = false
        return settings
    }

    static func savedImportStyle() -> ImportStyle {
        guard let data = UserDefaults.standard.data(forKey: importStyleKey),
              let style = try? JSONDecoder().decode(ImportStyle.self, from: data) else { return .none }
        return style
    }

    func setImportStyle(_ style: ImportStyle) {
        importStyle = style
        UserDefaults.standard.set(try? JSONEncoder().encode(style), forKey: Self.importStyleKey)
    }

    /// 导入后把选中的风格套到新照片上；风格已被删除时什么也不做。
    func runStyle(_ style: ImportStyle, on ids: [String]) async {
        let items = photos.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        switch style {
        case .none: return
        case .builtin(let id):
            runPhotoOperation(.style(id), items: items, label: "应用\(styles.first { $0.id == id }?.title ?? "风格")")
        case .mine(let id):
            guard let mine = myStyles.first(where: { $0.id == id }) else { return }
            runPhotoOperation(.personalStyle(mine.parameters, name: mine.name), items: items, label: "应用" + mine.name)
        }
        await batchTask?.value
    }

    func updateAutoImport(_ settings: AutoImportSettings) {
        let wasOn = autoImport.enabled
        autoImport = settings
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.autoImportKey)
        if settings.enabled && (!wasOn || autoImportTask == nil) { startAutoImport() }
        if !settings.enabled { stopAutoImport() }
    }

    func stopAutoImport() {
        autoImportTask?.cancel(); autoImportTask = nil
        autoImport.enabled = false
        autoImportWaiting = [:]
    }

    /// 文件夹里的照片，含子文件夹。相机传到一半的文件也会被列出来，由 `readyPaths` 把关。
    /// 「已上传」是平台工具放传完文件的地方，不再处理。
    nonisolated static func folderPhotos(_ folder: String) -> [String: Int] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .isDirectoryKey]
        guard let items = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [:] }
        var found: [String: Int] = [:]
        for case let item as URL in items {
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if item.lastPathComponent == "已上传" { items.skipDescendants() }
                continue
            }
            guard autoImportExtensions.contains(item.pathExtension.lowercased()), values.isRegularFile == true else { continue }
            found[item.path] = values.fileSize ?? 0
        }
        return found
    }

    nonisolated static let autoImportExtensions: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "rw2", "rwl", "orf", "pef", "srw", "3fr", "fff", "iiq", "x3f", "erf", "kdc", "dcr", "mrw", "mos", "mef", "raw"]

    /// 连续两次大小不变且不为空才算传完；返回可导入的路径，并更新下一轮要比较的大小。
    nonisolated static func readyPaths(current: [String: Int], previous: [String: Int], seen: Set<String>) -> [String] {
        current.filter { !seen.contains($0.key) && $0.value > 0 && previous[$0.key] == $0.value }.keys.sorted()
    }

    private func startAutoImport() {
        autoImportTask?.cancel()
        let folder = autoImport.folder
        var seen = autoImport.includeExisting ? Set<String>() : Set(Self.folderPhotos(folder).keys)
        autoImportCount = 0
        status = "正在监听 \((folder as NSString).lastPathComponent)"
        autoImportTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let current = Self.folderPhotos(folder)
                let ready = Self.readyPaths(current: current, previous: self.autoImportWaiting, seen: seen)
                self.autoImportWaiting = current
                // 用户正在操作时先攒着，空下来再处理；不抢正在进行的调整。
                guard !ready.isEmpty, !self.controlsBlocked else { continue }
                seen.formUnion(ready)
                await self.processAutoImport(ready)
            }
        }
    }

    private func processAutoImport(_ paths: [String]) async {
        let ids = await importQuietly(paths, title: (autoImport.folder as NSString).lastPathComponent, source: autoImport.folder)
        guard !ids.isEmpty else { return }
        autoImportCount += ids.count
        await runStyle(autoImport.style, on: ids)
        if autoImport.autoExport, let preset = (ExportPreset.builtins + exportPresets).first(where: { $0.id == autoImport.exportPreset }) {
            await performExport(items: photos.filter { ids.contains($0.id) }, options: preset.options)
        }
    }

    /// 监听到的新照片悄悄进当前图集：不切照片、不开整批预览，不打断正在调的那张。
    private func importQuietly(_ paths: [String], title: String, source: String) async -> [String] {
        var added: [String] = []
        let startsNew = photos.isEmpty
        for path in paths {
            do {
                let result: ImportResponse = try await engine.request("import", body: ["paths": [path]])
                for item in result.photos where !photos.contains(where: { $0.id == item.id }) {
                    var record = PhotoRecord(imported: item, assetID: item.id)
                    record.ready = true; photos.append(record)
                    added.append(item.id)
                }
            } catch { status = "没能导入 \((path as NSString).lastPathComponent)" }
        }
        guard !added.isEmpty else { return [] }
        if startsNew, let first = added.first { activate(first); selectedIDs = [first] }
        adoptImportedPhotos(intoNewAlbum: startsNew, title: title, source: source)
        refreshGrid()
        return added
    }

    /// 同一个浏览器留到 App 退出：关掉窗口不中断下载，也不用重新登录。
    var webImport: WebImportController {
        if let existing = webImportController { return existing }
        let created = WebImportController { [weak self] paths in self?.importDownloaded(paths) }
        webImportController = created
        return created
    }

    /// 从网页下载到的照片排队进当前图集；用户正在操作时等一等，不打断。
    func importDownloaded(_ paths: [String]) {
        let previous = webImportQueue
        webImportQueue = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            while self.controlsBlocked { try? await Task.sleep(for: .milliseconds(300)) }
            let source = (paths.first.map { ($0 as NSString).deletingLastPathComponent }) ?? ""
            _ = await self.importQuietly(paths, title: "网页导入", source: source)
        }
    }

    // MARK: 匹配曝光

    func matchExposure() {
        finishEditing()
        guard let source = current, !controlsBlocked else { return }
        let items = targets.filter { $0.id != source.id }
        guard !items.isEmpty else { return }
        batchWorking = true; progressDone = 0; progressTotal = items.count
        status = "正在匹配曝光"
        batchTask = Task {
            defer { batchWorking = false; batchTask = nil }
            struct Item: Decodable { var id: String; var exposure: Double; var temperature: Double; var tint: Double }
            struct Response: Decodable { var results: [Item] }
            struct MatchProgress: Decodable { let job: String?; let done: Int; let total: Int }
            let job = UUID().uuidString
            // /progress 由所有批量任务共用。只接收本次匹配的真实完成数量。
            let monitor = Task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    if let p: MatchProgress = try? await engine.get("progress"),
                       !Task.isCancelled, p.job == job, p.total == items.count {
                        progressDone = max(progressDone, min(p.done, p.total))
                    }
                }
            }
            defer { monitor.cancel() }
            do {
                let body: [String: Any] = [
                    "reference": ["id": source.assetID, "params": try EngineClient.object(source.parameters), "job": job],
                    "items": try items.map { ["id": $0.assetID, "params": try EngineClient.object($0.parameters)] },
                ]
                let response: Response = try await engine.request("match-exposure", body: body)
                try Task.checkCancellation()
                // 同一底片的多个编辑版本可拥有不同参数，按请求顺序回填，不能按 assetID 批量覆盖。
                guard response.results.count == items.count,
                      zip(items, response.results).allSatisfy({ $0.0.assetID == $0.1.id }) else {
                    throw EngineError(message: "匹配结果与所选照片不符，未应用调整。")
                }
                let indices = Dictionary(uniqueKeysWithValues: photos.indices.map { (photos[$0].id, $0) })
                guard ([source] + items).allSatisfy({ item in
                    guard let index = indices[item.id] else { return false }
                    return photos[index].snapshot == item.snapshot
                }) else {
                    throw EngineError(message: "匹配期间照片已更改，请重新匹配。")
                }
                let before = capture(items)
                for (item, result) in zip(items, response.results) {
                    guard let i = indices[item.id] else { continue }
                    photos[i].parameters.exposure = result.exposure
                    photos[i].parameters.temperature = result.temperature
                    photos[i].parameters.tint = result.tint
                    photos[i].previewPath = nil
                }
                recordChange("匹配曝光", before: before)
                progressDone = items.count
                status = "已匹配曝光：\(items.count) 张"
                refreshGrid()
            } catch {
                if Task.isCancelled { status = "已停止匹配曝光" }
                else { status = "匹配曝光未完成"; self.error = error.localizedDescription }
            }
        }
    }

    // MARK: 风格文件

    static let styleFileExtension = "suistyle"

    func exportStyleFile() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = (current?.lookName ?? "我的风格") + "." + Self.styleFileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try saveStyleFile(to: url); status = "已存储风格文件" } catch { self.error = error.localizedDescription }
    }

    func saveStyleFile(to url: URL) throws {
        guard let parameters = currentStyleParameters() else { return }
        let style = MyStyle(name: url.deletingPathExtension().lastPathComponent, parameters: parameters)
        try JSONEncoder().encode(style).write(to: url, options: .atomic)
    }

    func importStyleFile() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [UTType(filenameExtension: Self.styleFileExtension) ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try loadStyleFile(from: url) } catch { self.error = "这个文件不是风格文件" }
    }

    func loadStyleFile(from url: URL) throws {
        var style = try JSONDecoder().decode(MyStyle.self, from: Data(contentsOf: url))
        style.id = UUID()
        myStyles.append(style)
        styleFamily = "mine"
        status = "已载入风格：\(style.name)"
    }
}
