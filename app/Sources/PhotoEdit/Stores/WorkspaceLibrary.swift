import Foundation

/// 图集里的一张照片：源文件路径 + 这一刻的调整状态。
/// 不存缩略图和预览图——它们都在引擎的会话临时目录里，重启后会被清掉。
struct LibraryPhoto: Codable, Equatable {
    var path: String
    var assetID: String
    var parameters: AdjustmentParameters
    var operations: [RemovalOperation]
    var quality: QualitySettings
    var lookName: String
    var starred = false
    var excluded = false
}

/// 图集里的一步改动：这一步做完之后，涉及到的照片是什么样。
struct LibraryStep: Codable, Equatable, Identifiable {
    var id: String
    var date: Date
    var label: String
    var states: [String: LibraryPhoto]
}

/// 图集内持久化保存的轻量化对话记录（只存文字和参数摘要，不存临时预览图）。
struct SavedChatMessage: Codable, Equatable {
    var role: String
    var text: String
    var notes: [String] = []
    var wasUndone = false
}

/// 一次导入形成的图集。关掉应用再打开还在，跟 Lightroom 目录里的条目一个意思。
struct LibraryAlbum: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    /// 导入来源（文件夹或照片所在目录），用来区分同名图集
    var source: String
    var createdAt: Date
    var updatedAt: Date
    /// 列表里的缩略图直接用源文件，重启后依然有效
    var cover: String?
    var photos: [LibraryPhoto]
    /// 这个图集的改动记录，最新的在最后
    var steps: [LibraryStep]
    /// 这个图集独立的轻量化对话记录（最近 20 条）
    var chat: [SavedChatMessage] = []

    enum CodingKeys: String, CodingKey { case id, title, source, createdAt, updatedAt, cover, photos, steps, chat }
    init(id: String, title: String, source: String, createdAt: Date, updatedAt: Date, cover: String?,
         photos: [LibraryPhoto], steps: [LibraryStep], chat: [SavedChatMessage] = []) {
        self.id = id; self.title = title; self.source = source; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.cover = cover; self.photos = photos; self.steps = steps; self.chat = chat
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        source = try c.decode(String.self, forKey: .source)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        photos = try c.decode([LibraryPhoto].self, forKey: .photos)
        steps = try c.decode([LibraryStep].self, forKey: .steps)
        chat = try c.decodeIfPresent([SavedChatMessage].self, forKey: .chat) ?? []
    }
}

extension WorkspaceStore {
    // MARK: - 存盘位置

    /// `~/Library/Application Support/SuiTone/library.json`：开发模式和发行包共用一处，
    /// 不放在 engine.root，因为开发模式下那是项目目录。
    /// 单元测试跑起来实例化 Store 时也会走到这里，写进临时目录，别把用户的图集盖掉。
    static var libraryFile: URL {
        let environment = ProcessInfo.processInfo.environment
        let name = ProcessInfo.processInfo.processName
        let testing = name == "swiftpm-testing-helper" || name.hasSuffix("PackageTests")
            || name.hasSuffix(".xctest") || Bundle.main.bundlePath.hasSuffix(".xctest")
            || environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["SWIFT_TESTING_ENABLED"] != nil
        if testing {
            return FileManager.default.temporaryDirectory.appendingPathComponent("SuiTone-tests/library.json")
        }
        if let override = environment["SUITONE_LIBRARY_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("library.json")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SuiTone/library.json", isDirectory: false)
    }

    /// 实际用的文件：测试里由 `libraryDirectory` 指定，正常运行就是 `Self.libraryFile`。
    var libraryPath: URL {
        libraryDirectory.map { $0.appendingPathComponent("library.json") } ?? Self.libraryFile
    }

    // MARK: - 读写

    func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryPath) else { return }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let saved = try? decoder.decode([LibraryAlbum].self, from: data) else { return }
        let nonEmpty = saved.filter { !$0.photos.isEmpty }
        albums = nonEmpty.sorted { $0.updatedAt > $1.updatedAt }
        if nonEmpty.count != saved.count { writeLibrary() }
    }

    /// 写盘（原子替换）。图集最多几十个、每张照片只有参数，文件很小，直接覆盖不会卡。
    func writeLibrary() {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        do {
            let url = libraryPath
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(albums).write(to: url, options: .atomic)
        } catch { status = "图集记录未能保存：\(error.localizedDescription)" }
    }

    /// 拖动滑块时不要每次都写盘：停下来半秒再存。
    func scheduleLibrarySave() {
        libraryTask?.cancel()
        libraryTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            writeLibrary()
        }
    }

    /// 退出前把还没落盘的那一次改动写下去，免得刚改完就关掉丢记录。
    func flushLibrary() {
        libraryTask?.cancel(); libraryTask = nil
        guard !albums.isEmpty else { return }
        writeLibrary()
    }

    // MARK: - 当前图集

    var currentAlbum: LibraryAlbum? { albums.first { $0.id == currentAlbumID } }

    /// 图集名：一批照片来自同一个文件夹就用文件夹名，否则用张数。
    func albumTitle(for urls: [URL], expectedCount: Int? = nil) -> String {
        let folders = Set(urls.map { $0.hasDirectoryPath ? $0.lastPathComponent : $0.deletingLastPathComponent().lastPathComponent })
        if folders.count == 1, let name = folders.first, !name.isEmpty { return name }
        if urls.count == 1, let only = urls.first { return only.deletingPathExtension().lastPathComponent }
        return "\(expectedCount ?? photos.count) 张照片"
    }

    func libraryPhoto(_ snapshot: EditSnapshot, id: String) -> LibraryPhoto? {
        guard let photo = photos.first(where: { $0.id == id }) else { return nil }
        return LibraryPhoto(path: photo.imported.path, assetID: snapshot.assetID, parameters: snapshot.parameters,
                            operations: snapshot.operations, quality: snapshot.quality,
                            lookName: snapshot.lookName, starred: photo.starred, excluded: photo.excluded)
    }

    /// 把工作区里现在的样子写回当前图集。
    func syncAlbum() {
        guard let index = albums.firstIndex(where: { $0.id == currentAlbumID }) else { return }
        let previous = Dictionary(albums[index].photos.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let states = photos.map { photo in
            if photo.isMissing, let saved = previous[photo.imported.path] { return saved }
            return LibraryPhoto(path: photo.imported.path, assetID: photo.assetID, parameters: photo.parameters,
                         operations: photo.operations, quality: photo.quality, lookName: photo.lookName,
                         starred: photo.starred, excluded: photo.excluded)
        }
        guard !states.isEmpty else { return }
        let present = Set(states.map(\.path))
        let unavailable = albums[index].photos.filter { !present.contains($0.path) && !FileManager.default.fileExists(atPath: $0.path) }
        albums[index].photos = states + unavailable
        albums[index].cover = states.first?.path
        albums[index].updatedAt = Date()
        albums[index].steps = albumSteps
        albums[index].chat = chatMessages.suffix(20).map {
            SavedChatMessage(role: $0.role, text: $0.text, notes: $0.notes, wasUndone: $0.wasUndone)
        }
        scheduleLibrarySave()
    }

    /// 记一步改动。跟撤销栈并行：撤销栈只在本次运行有效，这里写进了图集，重启后还能看到、能点回去。
    @discardableResult func noteStep(_ label: String, after: [String: EditSnapshot]) -> String? {
        guard currentAlbumID != nil else { return nil }
        var states: [String: LibraryPhoto] = [:]
        for (id, snapshot) in after {
            if let saved = libraryPhoto(snapshot, id: id) { states[id] = saved }
        }
        guard !states.isEmpty else { return nil }
        let step = LibraryStep(id: UUID().uuidString, date: Date(), label: label, states: states)
        albumSteps.append(step)
        if albumSteps.count > 300 { albumSteps.removeFirst(albumSteps.count - 300) }
        syncAlbum()
        return step.id
    }

    /// 第一批照片开一个新图集；往已有工作区里添照片就并进当前图集。
    func adoptImportedPhotos(intoNewAlbum: Bool, title: String, source: String) {
        guard !photos.isEmpty else { return }
        if intoNewAlbum || currentAlbumID == nil {
            var album = LibraryAlbum(id: UUID().uuidString, title: title, source: source,
                                     createdAt: Date(), updatedAt: Date(), cover: photos.first?.imported.path,
                                     photos: [], steps: [])
            album.photos = photos.map { photo in
                LibraryPhoto(path: photo.imported.path, assetID: photo.assetID, parameters: photo.parameters,
                             operations: photo.operations, quality: photo.quality, lookName: photo.lookName,
                             starred: photo.starred, excluded: photo.excluded)
            }
            albums.insert(album, at: 0)
            currentAlbumID = album.id
            albumSteps = []
            activeStepID = nil
            resetAlbumConversation()
        }
        syncAlbum()
    }

    // MARK: - 打开 / 删除

    /// 打开一个图集：重新导入源文件，再把存下的调整盖上去。
    func openAlbum(_ album: LibraryAlbum) {
        guard !controlsBlocked else { return }
        guard !chatting else { status = "当前图集正在调色，可先停止对话再切换"; return }
        let existing = Set(photos.map { $0.imported.path })
        let missing = album.photos.filter { !FileManager.default.fileExists(atPath: $0.path) }
        let available = album.photos.filter { FileManager.default.fileExists(atPath: $0.path) }
        if album.id == currentAlbumID, existing == Set(album.photos.map(\.path)),
           Set(photos.filter(\.isMissing).map { $0.imported.path }) == Set(missing.map(\.path)) {
            syncAlbum(); return
        }
        finishEditing(); busy = true; status = "正在打开「\(album.title)」…"
        Task {
            defer { busy = false }
            do {
                let result: ImportResponse
                if available.isEmpty { result = ImportResponse(photos: [], errors: []) }
                else { result = try await engine.request("import", body: ["paths": available.map(\.path)]) }
                var records: [PhotoRecord] = []
                let savedByPath = Dictionary(album.photos.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                for item in result.photos {
                    guard let saved = savedByPath[item.path] else { continue }
                    struct Restored: Decodable { var id: String; var params: AdjustmentParameters }
                    var restored: Restored?
                    // 仅当照片包含移除杂物／AI 生成等底图操作时才请求 /restore 重放；纯调色参数直接沿用，大幅缩短重开耗时。
                    if !saved.operations.isEmpty {
                        restored = try? await engine.request("restore", body: ["path": item.path,
                                                                              "params": try EngineClient.object(saved.parameters),
                                                                              "operations": try saved.operations.map(EngineClient.object)])
                    }
                    var record = PhotoRecord(imported: item, assetID: restored?.id ?? item.id)
                    record.parameters = restored?.params ?? saved.parameters
                    record.operations = saved.operations; record.quality = saved.quality
                    record.lookName = saved.lookName; record.starred = saved.starred; record.excluded = saved.excluded
                    record.ready = true
                    records.append(record)
                }
                let missingPaths = Set(missing.map(\.path))
                let loadedPaths = Set(records.map(\.imported.path))
                for saved in album.photos where !loadedPaths.contains(saved.path) {
                    let imported = ImportedPhoto(id: "missing:" + saved.path, path: saved.path,
                        name: URL(fileURLWithPath: saved.path).lastPathComponent, thumbnail: "", original: "",
                        width: 1, height: 1, similarTo: nil)
                    var placeholder = PhotoRecord(imported: imported, assetID: saved.assetID)
                    placeholder.isMissing = true
                    placeholder.starred = saved.starred; placeholder.excluded = saved.excluded
                    records.append(placeholder)
                }
                let order = Dictionary(album.photos.enumerated().map { ($0.element.path, $0.offset) }, uniquingKeysWith: { first, _ in first })
                records.sort { (order[$0.imported.path] ?? .max) < (order[$1.imported.path] ?? .max) }
                guard !records.isEmpty else { throw EngineError(message: "这个图集里的照片都读不出来了") }
                photos = records; undoChanges = []; redoChanges = []
                currentAlbumID = album.id; albumSteps = album.steps
                activeStepID = album.steps.last?.id
                resetAlbumConversation(saved: album.chat)
                selectedIDs = Set(records.prefix(1).map(\.id))
                grid = records.count > 1
                activate(records.first?.id); refreshGrid()
                status = "已打开「\(album.title)」· \(records.count) 张" + (missingPaths.isEmpty ? "" : " · \(missingPaths.count) 张原图不在原位置")
                let unreadable = records.count - loadedPaths.count - missingPaths.count
                if unreadable > 0 { status += " · \(unreadable) 张原图无法读取" }
                if !result.errors.isEmpty { error = result.errors.joined(separator: "\n") }
            } catch { self.error = error.localizedDescription }
        }
    }

    func libraryWorkspaceState() -> LibraryWorkspaceState {
        LibraryWorkspaceState(photos: photos, albums: albums, album: currentAlbum, currentAlbumID: currentAlbumID,
            selectedIDs: selectedIDs, currentID: currentID, steps: albumSteps, activeStepID: activeStepID, grid: grid)
    }

    func restoreLibraryWorkspace(_ state: LibraryWorkspaceState) {
        albums = state.albums
        currentAlbumID = state.currentAlbumID
        photos = state.photos
        if let album = state.album, let index = albums.firstIndex(where: { $0.id == album.id }) { albums[index] = album }
        albumSteps = state.steps; activeStepID = state.activeStepID
        selectedIDs = state.selectedIDs; grid = state.grid
        activate(state.currentID)
        scheduleLibrarySave()
    }

    /// 请求确认移除指定图集（快捷键、右键、悬停 × 统一走这里）。
    func requestRemoveAlbum(_ album: LibraryAlbum) {
        guard !controlsBlocked else { return }
        guard album.id != currentAlbumID || !chatting else {
            status = "当前图集正在调色，可先停止对话"; return
        }
        pendingRemoval = .album(album)
    }

    /// 请求确认从当前图集移除指定一张或多张照片。
    func requestRemovePhotos(_ ids: [String]) {
        guard !controlsBlocked else { return }
        guard !chatting else {
            status = "当前图集正在调色，可先停止对话"; return
        }
        let idSet = Set(ids)
        let matched = photos.filter { idSet.contains($0.id) }
        guard !matched.isEmpty else { return }
        let matchedPaths = Set(matched.map { $0.imported.path })
        let remainingInAlbum: Int = {
            if let album = currentAlbum {
                return album.photos.filter { !matchedPaths.contains($0.path) }.count
            }
            return photos.count - matched.count
        }()
        pendingRemoval = .photos(
            ids: matched.map(\.id),
            names: matched.map { $0.imported.name },
            albumTitle: currentAlbum?.title ?? "当前图集",
            emptiesAlbum: remainingInAlbum == 0 && currentAlbumID != nil
        )
    }

    /// 快捷键 ⌘⌫ 或多选条「移除所选」统一入口：多选时移除全部所选，单选时移除当前照片；若当前图集无照片则移除该图集。
    func requestRemoveSelectedPhotos() {
        let orderedSelected = photos.filter { selectedIDs.contains($0.id) }.map(\.id)
        if !orderedSelected.isEmpty {
            requestRemovePhotos(orderedSelected)
        } else if let id = currentID {
            requestRemovePhotos([id])
        } else if let album = currentAlbum {
            requestRemoveAlbum(album)
        }
    }

    /// 执行已确认的破坏性操作（统一走高对比度确认框后触发）。
    func confirmPendingRemoval() {
        guard let item = pendingRemoval else { return }
        pendingRemoval = nil
        switch item {
        case .album(let album):
            removeAlbumWithUndo(album.id)
        case .photos(let ids, _, _, _):
            removePhotosFromAlbum(ids)
        case .clearChat:
            clearCurrentChat()
        case .clearHistory:
            clearSteps()
        case .resetOriginal:
            resetToOriginal()
        }
    }

    func requestResetToOriginal() {
        guard !targets.isEmpty, !controlsBlocked else { return }
        pendingRemoval = .resetOriginal(count: targets.count)
    }

    func requestClearCurrentChat() {
        guard !chatMessages.isEmpty, !chatting else { return }
        pendingRemoval = .clearChat
    }

    func requestClearHistory() {
        guard !albumSteps.isEmpty else { return }
        pendingRemoval = .clearHistory
    }

    /// 只移除当前图集中的单张照片，不对原文件执行任何磁盘操作。
    func removePhotoFromAlbum(_ id: String) {
        removePhotosFromAlbum([id])
    }

    /// 只移除当前图集中的一张或多张照片（一次操作记一条撤销记录）；若移除后图集已空，一并从列表移出并支持 ⌘Z 完整撤销。
    func removePhotosFromAlbum(_ ids: [String]) {
        guard !controlsBlocked else { return }
        let idSet = Set(ids)
        guard let firstPosition = photos.firstIndex(where: { idSet.contains($0.id) }) else { return }
        let removedPhotos = photos.filter { idSet.contains($0.id) }
        let removedPaths = Set(removedPhotos.map { $0.imported.path })
        finishEditing()
        syncAlbum()
        let before = libraryWorkspaceState()
        var removedEmptyAlbumTitle: String?
        if let index = albums.firstIndex(where: { $0.id == currentAlbumID }) {
            albums[index].photos.removeAll { removedPaths.contains($0.path) }
            albums[index].cover = albums[index].photos.first?.path
            albums[index].updatedAt = Date()
            if albums[index].photos.isEmpty {
                removedEmptyAlbumTitle = albums[index].title
                albums.remove(at: index)
            }
        }
        albumSteps = albumSteps.compactMap { step in
            var copy = step
            copy.states = copy.states.filter { !removedPaths.contains($0.value.path) }
            return copy.states.isEmpty ? nil : copy
        }
        photos.removeAll { idSet.contains($0.id) }
        selectedIDs.subtract(idSet)
        redoChanges = []
        if removedEmptyAlbumTitle != nil {
            currentAlbumID = nil
            albumSteps = []
            activeStepID = nil
            currentID = nil
            selectedIDs = []
            resetAlbumConversation()
            clearAnalysis("移除空图集"); overlay = ""; grid = false
        } else {
            if let cur = currentID, idSet.contains(cur) {
                let next = photos.isEmpty ? nil : photos[min(firstPosition, photos.count - 1)].id
                selectedIDs = next.map { Set([$0]) } ?? []
                activate(next)
            } else if selectedIDs.isEmpty, let cur = currentID {
                selectedIDs = [cur]
            }
            if let index = albums.firstIndex(where: { $0.id == currentAlbumID }) { albums[index].steps = albumSteps }
            syncAlbum()
        }
        writeLibrary()
        let count = removedPhotos.count
        let label = removedEmptyAlbumTitle.map { "移除图集「\($0)」" }
            ?? (count > 1 ? "从图集移除 \(count) 张照片" : "从图集移除照片")
        var change = WorkspaceChange(label: label, before: [:], after: [:])
        change.libraryBefore = before; change.libraryAfter = libraryWorkspaceState()
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        status = removedEmptyAlbumTitle.map { "已移除图集「\($0)」· ⌘Z 可撤销 · 原文件保留" }
            ?? (count > 1 ? "已从图集移除 \(count) 张照片 · ⌘Z 可撤销 · 原文件保留" : "已从图集移除照片 · ⌘Z 可撤销 · 原文件保留")
    }

    /// 快捷键（⇧⌘⌫）移除整个图集：只移出列表不删磁盘原图，且支持 ⌘Z 完整撤销。
    func removeAlbumWithUndo(_ id: String) {
        guard !controlsBlocked, id != currentAlbumID || !chatting else {
            status = "当前图集正在调色，可先停止对话"; return
        }
        guard let album = albums.first(where: { $0.id == id }) else { return }
        finishEditing()
        syncAlbum()
        let before = libraryWorkspaceState()
        albums.removeAll { $0.id == id }
        redoChanges = []
        if currentAlbumID == id {
            currentAlbumID = nil; albumSteps = []
            photos = []; references = []; selectedIDs = []; currentID = nil
            resetAlbumConversation()
            clearAnalysis("移除图集"); overlay = ""; activeStepID = nil; grid = false
        }
        writeLibrary()
        var change = WorkspaceChange(label: "移除图集「\(album.title)」", before: [:], after: [:])
        change.libraryBefore = before; change.libraryAfter = libraryWorkspaceState()
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        status = "已移除图集「\(album.title)」· ⌘Z 可撤销 · 原文件保留"
    }

    /// 删除一个图集：只删记录，不动磁盘上的照片。
    func deleteAlbum(_ id: String) {
        guard id != currentAlbumID || !chatting else { status = "当前图集正在调色，可先停止对话"; return }
        guard let album = albums.first(where: { $0.id == id }) else { return }
        albums.removeAll { $0.id == id }
        writeLibrary()
        if currentAlbumID == id {
            currentAlbumID = nil; albumSteps = []
            photos = []; references = []; selectedIDs = []; currentID = nil
            resetAlbumConversation()
            clearAnalysis("删除图集"); overlay = ""; undoChanges = []; redoChanges = []; activeStepID = nil
            status = "已移除图集「\(album.title)」，照片文件未删除"
        }
    }

    func renameAlbum(_ id: String, to title: String) {
        guard let index = albums.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        albums[index].title = trimmed
        albums[index].updatedAt = Date()
        writeLibrary()
    }

    /// 清空工作区，准备导入新的一批照片（原来的图集留在列表里）。
    func startFreshWorkspace() {
        guard !controlsBlocked else { return }
        guard !chatting else { status = "当前图集正在调色，可先停止对话再新建图集"; return }
        finishEditing()
        syncAlbum()
        photos = []; references = []; selectedIDs = []; currentID = nil
        currentAlbumID = nil; albumSteps = []
        resetAlbumConversation()
        clearAnalysis("新建工作区"); overlay = ""; undoChanges = []; redoChanges = []; grid = false; activeStepID = nil
        status = "已新建图集，请选择照片"
        chooseImport()
    }

    func resetAlbumConversation(saved: [SavedChatMessage] = []) {
        portraitEditingPhotoID = nil
        showLocalOverlay(nil)
        suggestions = []; suggestionSource = "local"
        batchToneOverviewTask?.cancel(); batchToneOverviewTask = nil
        chatMessages = saved.map {
            ChatMessage(role: $0.role, text: $0.text, notes: $0.notes, wasUndone: $0.wasUndone)
        }
        assistantHistoryStart = chatMessages.count
        chatDraft = ""
        references = []; referenceScopes = [:]
    }

    // MARK: - 历史

    /// 回到某一步之后的样子。这是「跳转」不是「删除」：后面的步骤都保留在历史里，
    /// 跳转本身记成一步可撤销操作，随时能用 ⌘Z 退回跳转前、或再点后面的步骤跳回去。
    func revertToStep(_ step: LibraryStep) {
        guard !controlsBlocked else { return }
        finishEditing()
        var after: [String: EditSnapshot] = [:]
        for (id, saved) in step.states {
            after[id] = EditSnapshot(assetID: saved.assetID, parameters: saved.parameters, operations: saved.operations,
                                      label: step.label, lookName: saved.lookName, notes: [], quality: saved.quality)
        }
        guard !after.isEmpty else { return }
        // 跳转前这些照片的样子，供撤销返回
        var before: [String: EditSnapshot] = [:]
        for id in after.keys {
            guard let photo = photos.first(where: { $0.id == id }) else { continue }
            var origin = photo.snapshot; origin.label = step.label
            before[id] = origin
        }
        guard before != after else { status = "已经在这一步"; return }
        applyStates(after)
        // 记成一步可撤销的跳转：不带 stepID（撤销时不会误删历史），带 jumpStepID 供重做时高亮目标。
        var change = WorkspaceChange(label: "回到「\(step.label)」", before: before, after: after)
        change.jumpStepID = step.id
        change.fromStepID = activeStepID
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        redoChanges = []
        activeStepID = step.id
        syncAlbum()
        status = "已回到「\(step.label)」，可 ⌘Z 返回"
    }

    func deleteStep(_ step: LibraryStep) {
        albumSteps.removeAll { $0.id == step.id }
        syncAlbum()
        status = "已删除一条历史记录"
    }

    func clearSteps() {
        guard !albumSteps.isEmpty else { return }
        albumSteps = []
        syncAlbum()
        status = "已清空历史记录，照片保持现在的样子"
    }
}
