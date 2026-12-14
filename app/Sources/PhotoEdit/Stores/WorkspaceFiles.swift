import SwiftUI
import AppKit

extension WorkspaceStore {
    func chooseImport(reference: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = !reference; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.message = reference ? "选择参考图，匹配色彩与影调" : "选择照片或文件夹"
        if !reference {
            let accessory = NSHostingView(rootView: ImportPanelAccessory(store: self))
            accessory.frame.size = accessory.fittingSize
            panel.accessoryView = accessory; panel.isAccessoryViewDisclosed = true
        }
        if panel.runModal() == .OK { importURLs(panel.urls, reference: reference, style: reference ? .none : importStyle) }
    }

    func importURLs(_ urls: [URL], reference: Bool = false, style: ImportStyle = .none) {
        guard !controlsBlocked else { return }
        guard reference || !chatting else { status = "当前图集正在调色，可先停止对话再导入"; return }
        // 空工作区里导入＝开一个新图集；已经有照片时再导入，照片并进当前图集。
        let startsNewAlbum = photos.isEmpty
        let reviewWhileImporting = !reference && style == .none && !cropEditing && ["adjust", "chat"].contains(inspectorTab)
        let source = urls.first.map { $0.hasDirectoryPath ? $0.path : $0.deletingLastPathComponent().path } ?? ""
        // 加参考图也走撤销栈：拉错了整张照片按 ⌘Z 就能退回去。
        let referenceOrigin = reference ? referenceState : nil
        finishEditing(); importing = true; progressDone = 0; progressTotal = 0
        status = reference ? "正在读取参考图…" : "正在查找照片…"
        importTask = Task {
            defer {
                canReviewDuringImport = false; importing = false; importTask = nil
            }
            do {
                struct Scanned: Decodable { var paths: [String]; var errors: [String] }
                let scan: Scanned = try await engine.request("scan", body: ["paths": urls.map(\.path)])
                if !reference, startsNewAlbum, !Task.isCancelled,
                   let existing = albums.first(where: { Set($0.photos.map(\.path)) == Set(scan.paths) }) {
                    importing = false
                    openAlbum(existing)
                    return
                }
                progressTotal = scan.paths.count
                var failures = scan.errors
                // 这一轮新加进来的照片。往已有图集里补照片时，光标应该落在新照片上，
                // 而不是还停在上一张——否则刚导入的照片看上去像没进来。
                var addedIDs: [String] = []
                var addedReferences = 0
                var duplicates = 0
                var known = Set(photos.map(\.id))
                var knownReferences = Set(references.map(\.id))
                while progressDone < scan.paths.count {
                    if Task.isCancelled { status = "已停止导入，已经读入的照片保留"; break }
                    let start = progressDone
                    let end = min(start + (start == 0 ? 1 : 16), scan.paths.count)
                    let paths = Array(scan.paths[start..<end])
                    status = "\(reference ? "读取参考" : "导入照片") \(start + 1)–\(end)/\(progressTotal)"
                    let result: ImportResponse
                    do { result = try await engine.request("import", body: ["paths": paths]) }
                    catch where Task.isCancelled { status = "已停止导入，已经读入的照片保留"; break }
                    failures += result.errors
                    var imported: [PhotoRecord] = []
                    for item in result.photos {
                        if reference {
                            if knownReferences.insert(item.id).inserted {
                                references.append(item)
                                addedReferences += 1
                            } else { duplicates += 1 }
                        } else if known.insert(item.id).inserted {
                            var record = PhotoRecord(imported: item, assetID: item.id)
                            record.ready = true; imported.append(record)
                            addedIDs.append(item.id)
                        } else { duplicates += 1 }
                    }
                    photos.append(contentsOf: imported)
                    if reviewWhileImporting, !imported.isEmpty {
                        if !canReviewDuringImport, let first = imported.first {
                            adoptImportedPhotos(intoNewAlbum: startsNewAlbum, title: albumTitle(for: urls, expectedCount: scan.paths.count), source: source)
                            canReviewDuringImport = true
                            selectedIDs = [first.id]; grid = false; activate(first.id)
                        } else {
                            syncAlbum()
                        }
                    } else if startsNewAlbum, currentID == nil, let first = imported.first {
                        currentID = first.id; selectedIDs = [first.id]
                    }
                    progressDone += paths.count
                }
                if !Task.isCancelled {
                    status = Self.importSummary(added: reference ? addedReferences : addedIDs.count,
                                                duplicates: duplicates, failures: failures.count, reference: reference)
                }
                if !failures.isEmpty { error = failures.joined(separator: "\n") }
                if let origin = referenceOrigin { recordReferenceChange("添加参考图", before: origin) }
                if !reference, !canReviewDuringImport {
                    // 选中并切到刚导入的那张；一次导入多张时才进整批预览。
                    // 裁切框还有未应用的改动时 activate 会先问一句，这时光标没动，选中也别动。
                    if let newest = addedIDs.first {
                        activate(newest)
                        if currentID == newest {
                            selectedIDs = [newest]
                            grid = addedIDs.count > 1 && inspectorTab != "repair"
                        }
                    }
                    if !addedIDs.isEmpty {
                        adoptImportedPhotos(intoNewAlbum: startsNewAlbum, title: albumTitle(for: urls), source: source)
                    }
                    refreshGrid(); loadStyleTiles()
                    if analysis == nil { loadAnalysis() }
                    importing = false
                    if !Task.isCancelled { await runStyle(style, on: addedIDs) }
                } else if canReviewDuringImport {
                    importing = false
                    refreshGrid(); loadStyleTiles()
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    static func importSummary(added: Int, duplicates: Int, failures: Int, reference: Bool = false) -> String {
        let name = reference ? "参考图" : "照片"
        let result: String
        if added > 0 {
            result = "\(name)已导入 · \(added) 张"
        } else if failures > 0 {
            result = "未能导入\(name)"
        } else if duplicates > 0 {
            result = reference ? "没有新增参考图" : "没有新增照片"
        } else {
            result = "没有找到可导入的\(name)"
        }
        var details = [result]
        if duplicates > 0 { details.append("\(duplicates) 张已在\(reference ? "参考图中" : "图集中")") }
        if failures > 0 { details.append("\(failures) 项未能读取") }
        return details.joined(separator: " · ")
    }

    func stopBatch() {
        importTask?.cancel(); batchTask?.cancel()
    }

    func chooseExportFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.canCreateDirectories = true; panel.directoryURL = URL(fileURLWithPath: exportFolder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportFolder = url.path
        UserDefaults.standard.set(url.path, forKey: Self.exportFolderKey)
    }

    func export() {
        let items = targets
        guard !items.isEmpty else { return }
        let options = exportOptions
        showExportOptions = false
        Task { await performExport(items: items, options: options, trackFailures: true) }
    }

    @discardableResult
    func performExport(items: [PhotoRecord], options: ExportOptions, trackFailures: Bool = false) async -> [String] {
        let jobs = items.enumerated().map { ExportJob(index: $0.offset, photo: $0.element) }
        return await performExport(jobs: jobs, destination: exportFolder, options: options, trackFailures: trackFailures)
    }

    @discardableResult
    func retryFailedExport() async -> [String] {
        guard !controlsBlocked, let report = exportFailureReport else { return [] }
        var options = report.options
        options.subfolder = ""
        showExportFailures = false
        return await performExport(jobs: report.issues.map(\.job), destination: report.directory,
                                   options: options, trackFailures: true)
    }

    private func performExport(jobs: [ExportJob], destination: String, options: ExportOptions,
                               trackFailures: Bool) async -> [String] {
        busy = true; status = "正在导出…"
        defer { busy = false }
        let progressTask = Task {
            while !Task.isCancelled {
                if let (done,total,name) = try? await engine.progress(), total > 0, !Task.isCancelled {
                    status = "导出 \(min(done + 1,total))/\(total) · \(name)"
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        defer { progressTask.cancel() }
        do {
            var options = options
            if options.format == "raw_xmp" { options.lut = false }
            let items: [[String: Any]] = try jobs.map { job in
                ["id": job.photo.assetID, "output_index": job.index,
                 "params": try EngineClient.object(job.photo.parameters), "quality": try EngineClient.object(job.photo.quality)]
            }
            let body: [String: Any] = ["items": items, "destination": destination,
                                       "options": try EngineClient.object(options), "report_failures": trackFailures]
            let result: ExportResponse = try await engine.request("export", body: body)
            lastExport = result.directory
            status = Self.exportSummary(result)
            let failed = result.failed ?? []
            if trackFailures {
                let jobsByIndex = Dictionary(uniqueKeysWithValues: jobs.map { ($0.index, $0) })
                let issues = failed.compactMap { failure -> ExportIssue? in
                    guard let index = failure.outputIndex, let job = jobsByIndex[index] else { return nil }
                    return ExportIssue(job: job, failure: failure)
                }
                exportFailureReport = issues.isEmpty ? nil : ExportFailureReport(directory: result.directory, options: options, issues: issues)
                if issues.count != failed.count { setExportFailureAlert(failed) }
            } else if !failed.isEmpty {
                setExportFailureAlert(failed)
            }
            return result.files
        } catch {
            status = "导出失败"
            self.error = error.localizedDescription
            return []
        }
    }

    private func setExportFailureAlert(_ failed: [ExportFailure]) {
        let detail = failed.prefix(3).map { "\($0.name)\n\($0.error)" }.joined(separator: "\n\n")
        error = "导出失败 \(failed.count) 张\n\n" + detail
    }

    func openInPhotoshop(_ path: String) {
        let url = URL(fileURLWithPath: path)
        let photoshop = ["com.adobe.Photoshop", "com.adobe.Photoshop.Beta"].compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        if let photoshop {
            NSWorkspace.shared.open([url], withApplicationAt: photoshop, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            status = "没有找到 Photoshop，已在访达中显示 PSD"
        }
    }

    nonisolated static func exportSummary(_ result: ExportResponse) -> String {
        var parts = ["已导出 \(result.files.count) 张"]
        if let skipped = result.skipped, skipped > 0 { parts.append("跳过已有 \(skipped) 张") }
        if let failed = result.failed, !failed.isEmpty { parts.append("失败 \(failed.count) 张") }
        return parts.joined(separator: "，")
    }

    // MARK: 导出预设

    static let exportFolderKey = "exportFolder", exportPresetsKey = "exportPresets"

    static func savedExportFolder() -> String {
        if let saved = UserDefaults.standard.string(forKey: exportFolderKey), FileManager.default.fileExists(atPath: saved) { return saved }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
    }

    static func savedExportPresets() -> [ExportPreset] {
        guard let data = UserDefaults.standard.data(forKey: exportPresetsKey) else { return [] }
        return (try? JSONDecoder().decode([ExportPreset].self, from: data)) ?? []
    }

    private func persistExportPresets() {
        UserDefaults.standard.set(try? JSONEncoder().encode(exportPresets), forKey: Self.exportPresetsKey)
    }

    func addExportPreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = ExportPreset(name: trimmed, options: exportOptions)
        exportPresets.append(preset); selectedExportPreset = preset.id
        persistExportPresets()
    }

    func removeSelectedExportPreset() {
        exportPresets.removeAll { $0.id == selectedExportPreset }
        selectedExportPreset = ExportPreset.builtins[0].id
        exportOptions = ExportPreset.builtins[0].options
        persistExportPresets()
    }

    func selectExportPreset(_ preset: ExportPreset) {
        selectedExportPreset = preset.id
        exportOptions = preset.options
    }

    func importExportPreset() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.init(filenameExtension: ExportPreset.fileExtension) ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try loadExportPreset(from: url) } catch { self.error = "这个文件不是导出预设" }
    }

    func loadExportPreset(from url: URL) throws {
        var preset = try JSONDecoder().decode(ExportPreset.self, from: Data(contentsOf: url))
        preset.id = UUID().uuidString
        // 别人机器上的水印图路径在这里不存在，留着只会导出时报错。
        if let logo = preset.options.watermark?.logo, !FileManager.default.fileExists(atPath: logo) { preset.options.watermark?.logo = nil }
        exportPresets.append(preset); selectExportPreset(preset)
        persistExportPresets()
    }

    func exportExportPreset() {
        let source = (ExportPreset.builtins + exportPresets).first { $0.id == selectedExportPreset }
        let panel = NSSavePanel(); panel.nameFieldStringValue = (source?.name ?? "导出预设") + "." + ExportPreset.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try saveExportPreset(named: source?.name ?? "导出预设", to: url) } catch { self.error = error.localizedDescription }
    }

    func saveExportPreset(named name: String, to url: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(ExportPreset(name: name, options: exportOptions)).write(to: url, options: .atomic)
    }

    func saveProject() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "照片调整-\(Int(Date().timeIntervalSince1970)).suitone"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let project = ProjectRecipe(photos: photos.map { ProjectPhoto(path: $0.imported.path, params: $0.parameters, operations: $0.operations, quality: $0.quality) }, options: exportOptions)
            let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase; encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(project).write(to: url, options: .withoutOverwriting)
            status = "已保存调整记录，原图保持不变"
        } catch { self.error = error.localizedDescription }
    }

    func openProject(_ inputURL: URL? = nil) {
        guard !controlsBlocked else { return }
        let url: URL
        if let inputURL { url = inputURL }
        else {
            let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
                let project = try decoder.decode(ProjectRecipe.self, from: Data(contentsOf: url))
                guard project.version == 1 else { throw EngineError(message: "无法读取此版本的调整记录") }
                let result: ImportResponse = try await engine.request("import", body: ["paths": project.photos.map(\.path)])
                var records: [PhotoRecord] = []
                for item in result.photos {
                    guard let saved = project.photos.first(where: { $0.path == item.path }) else { continue }
                    struct Restored: Decodable { var id: String; var params: AdjustmentParameters }
                    let response: Restored = try await engine.request("restore", body: ["path": item.path, "params": try EngineClient.object(saved.params), "operations": try saved.operations.map(EngineClient.object)])
                    var record = PhotoRecord(imported: item, assetID: response.id)
                    record.parameters = response.params; record.operations = saved.operations
                    record.quality = saved.restoredQuality(options: project.options)
                    record.lookName = "已保存的调整"; record.ready = true; records.append(record)
                }
                photos = records; exportOptions = project.options; undoChanges = []; redoChanges = []
                currentAlbumID = nil; albumSteps = []; activeStepID = nil
                adoptImportedPhotos(intoNewAlbum: true, title: url.deletingPathExtension().lastPathComponent,
                                    source: url.deletingLastPathComponent().path)
                selectedIDs = Set(records.prefix(1).map(\.id)); activate(records.first?.id); grid = records.count > 1; refreshGrid()
                if !result.errors.isEmpty { error = result.errors.joined(separator: "\n") }
            } catch { self.error = error.localizedDescription }
        }
    }
}
