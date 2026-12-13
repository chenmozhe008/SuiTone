import Foundation

/// 引擎量出来的一张照片。判定放在界面这边，用户拖滑块时不用重新分析。
struct CullFace: Decodable, Equatable {
    var box: [Double]
    var blink: Double?
    var focus: Double?
    var crop: String?
    var eyeCrop: String? = nil
    var expression: Expression? = nil
    struct Expression: Decodable, Equatable {
        var score: Double
        var tags: [String]
    }
}

struct CullMetrics: Decodable, Equatable {
    var focus: Double
    var faces: [CullFace]
    var eyesChecked: Bool
    var highlight: Double
    var shadow: Double
    var median: Double
    var time: Double?
    var bits: [Int]
    var scene: String?
    var cropHint: String?
    var isRaw: Bool? = nil
    var sceneFeature: [Double]? = nil
    var qualityHints: [String]? = nil

    var sceneKey: String { scene ?? "scene" }
    static let sceneOrder = ["portrait", "group", "stage", "audience", "establishing", "landscape", "night", "scene"]
    static func sceneTitle(_ key: String) -> String {
        switch key {
        case "portrait": return "人像特写"
        case "group": return "合影与人物"
        case "stage": return "舞台与发言"
        case "audience": return "观众与会场"
        case "establishing": return "空镜"
        case "landscape": return "室外风光"
        case "night": return "夜景与暗场"
        default: return "其他场景"
        }
    }
    static func sceneIcon(_ key: String) -> String {
        switch key {
        case "portrait": return "person.crop.rectangle"
        case "group": return "person.3"
        case "stage": return "mic"
        case "audience": return "person.2.wave.2"
        case "establishing": return "camera.aperture"
        case "landscape": return "mountain.2"
        case "night": return "moon.stars"
        default: return "photo"
        }
    }
}

enum CullReason: String, Hashable {
    case closedEyes = "闭眼", blurry = "虚焦", overexposed = "过曝", underexposed = "欠曝", notBest = "连拍里还有更好的"
}

struct CullVerdict: Equatable {
    var pick: Bool
    var reasons: [CullReason]
    var closedFaces: [CullFace]
}

/// 用户定的标准。灵敏度 0–1，越大越容易判为有问题。
struct CullCriteria: Equatable {
    var closedEyes = true
    var eyeSensitivity = 0.5
    var blurry = true
    var blurSensitivity = 0.5
    var exposure = false
    var burst = true
    var considerExpression = false

    /// 灵敏度 0.5 时闭眼线是 0.42：实测闭眼 0.44–0.68，睁眼不超过 0.28。
    var blinkLine: Double { 0.57 - 0.3 * eyeSensitivity }
    /// 清晰度低于这批中位数的这个比例算虚焦；同一批照片互相比，不用绝对值。
    var focusShare: Double { 0.04 + 0.32 * blurSensitivity }
}

enum CullDecider {
    /// 一张照片的问题。人脸清晰度优先：背景清楚而脸糊了，也算虚焦。
    static func reasons(_ metrics: CullMetrics, criteria: CullCriteria, medianFocus: Double) -> (reasons: [CullReason], closed: [CullFace]) {
        var reasons: [CullReason] = []
        let closed = criteria.closedEyes ? metrics.faces.filter { face in
            face.blink.map { $0 >= criteria.blinkLine } ?? false
        } : []
        if !closed.isEmpty { reasons.append(.closedEyes) }
        if criteria.blurry, metrics.focus < 12 || (medianFocus > 0 && metrics.focus < medianFocus * criteria.focusShare) {
            reasons.append(.blurry)
        }
        if criteria.exposure {
            let raw = metrics.isRaw == true
            if metrics.highlight > (raw ? 0.55 : 0.35) { reasons.append(.overexposed) }
            if metrics.shadow > (raw ? 0.78 : 0.6) || metrics.median < (raw ? 6 : 12) { reasons.append(.underexposed) }
        }
        return (reasons, closed)
    }

    /// 连拍里挑最好的：睁眼的人多优先，其次清晰度。
    static func score(_ metrics: CullMetrics, criteria: CullCriteria) -> Double {
        let known = criteria.closedEyes ? metrics.faces.compactMap(\.blink) : []
        let open = known.filter { $0 < criteria.blinkLine }.count
        let closed = known.count - open
        let sharp = metrics.faces.compactMap(\.focus).min() ?? metrics.focus
        let expression = criteria.considerExpression ? (metrics.faces.compactMap { $0.expression?.score }.min() ?? 0) : 0
        return Double(open - closed * 3) * 4 + log(max(sharp, 1)) + 2 * expression
    }

    static func decide(ids: [String], metrics: [String: CullMetrics], groups: [String: Int], criteria: CullCriteria) -> [String: CullVerdict] {
        let measured = ids.compactMap { metrics[$0]?.focus }.sorted()
        let median = measured.isEmpty ? 0 : measured[measured.count / 2]
        var verdicts: [String: CullVerdict] = [:]
        for id in ids {
            guard let item = metrics[id] else { continue }
            let found = reasons(item, criteria: criteria, medianFocus: median)
            verdicts[id] = CullVerdict(pick: found.reasons.isEmpty, reasons: found.reasons, closedFaces: found.closed)
        }
        guard criteria.burst else { return verdicts }
        for group in Set(groups.values) {
            let members = ids.filter { groups[$0] == group && metrics[$0] != nil }
            guard members.count > 1 else { continue }
            let best = members.filter { verdicts[$0]?.pick == true }.max {
                score(metrics[$0]!, criteria: criteria) < score(metrics[$1]!, criteria: criteria)
            }
            // 一组全有问题时不替用户硬选一张：都留在拒绝里，让人看。
            for id in members where id != best && verdicts[id]?.pick == true {
                verdicts[id]?.pick = false
                verdicts[id]?.reasons.append(.notBest)
            }
        }
        return verdicts
    }
}

extension WorkspaceStore {
    var cullBackgroundEnabled: Bool {
        guard let album = currentAlbumID else { return false }
        return cullBackgroundAlbumID == album
    }

    func setCullBackground(_ enabled: Bool) {
        cullBackgroundAlbumID = enabled ? currentAlbumID : nil
        scheduleCullForNewPhotos()
    }

    func scheduleCullForNewPhotos() {
        guard cullBackgroundEnabled, !cullAnalysisRunning,
              photos.contains(where: { cullMetrics[$0.assetID] == nil && !cullFailed.contains($0.id) }) else { return }
        Task(priority: .utility) { await analyzeForCulling(background: true) }
    }

    /// 分小批回传。关掉筛片窗也可继续修图；只更新启动时的图集。
    func analyzeForCulling(background: Bool = false) async {
        guard !cullAnalysisRunning else { return }
        let album = currentAlbumID
        cullAnalysisRunning = true
        defer { cullAnalysisRunning = false }
        if !background { cullFailed = [] }
        struct Measured: Decodable {
            let results: [String: CullMetrics]
            let failed: [String]
        }
        var attempted = Set(photos.filter { cullFailed.contains($0.id) }.map(\.assetID))
        while !Task.isCancelled, currentAlbumID == album, !background || cullBackgroundEnabled {
            var group = photos.filter { cullMetrics[$0.assetID] == nil && !attempted.contains($0.assetID) }
            let chunkSize = background ? 2 : 4
            if group.count > chunkSize { group = Array(group.prefix(chunkSize)) }
            guard !group.isEmpty else { break }
            attempted.formUnion(group.map(\.assetID))
            do {
                let batch: Measured = try await engine.request("cull-batch", body: ["ids": group.map(\.assetID)])
                guard !Task.isCancelled, currentAlbumID == album else { return }
                cullMetrics.merge(batch.results, uniquingKeysWith: { _, newest in newest })
                let failed = Set(batch.failed)
                cullFailed.formUnion(group.filter { failed.contains($0.assetID) }.map(\.id))
            } catch {
                guard !Task.isCancelled, currentAlbumID == album else { return }
                cullFailed.formUnion(group.map(\.id))
            }
            cullProgress = photos.filter { cullMetrics[$0.assetID] != nil || cullFailed.contains($0.id) }.count
            await refreshCullGroups()
        }
        guard !Task.isCancelled, currentAlbumID == album else { return }
        cullProgress = photos.filter { cullMetrics[$0.assetID] != nil || cullFailed.contains($0.id) }.count
    }

    private func refreshCullGroups() async {
        struct Response: Decodable { var groups: [Int?]; var scenes: [String?]? }
        struct Item: Encodable { var bits: [Int]; var time: Double?; var scene: String?; var sceneFeature: [Double]? }
        let album = currentAlbumID
        let measured = photos.compactMap { photo in cullMetrics[photo.assetID].map { (photo, $0) } }
        guard measured.count > 1 else { return }
        do {
            let items = try measured.map { try EngineClient.object(Item(bits: $0.1.bits, time: $0.1.time, scene: $0.1.scene, sceneFeature: $0.1.sceneFeature)) }
            let response: Response = try await engine.request("cull-groups", body: ["items": items])
            guard currentAlbumID == album else { return }
            var groups: [String: Int] = [:]
            for (entry, group) in zip(measured, response.groups) { if let group { groups[entry.0.id] = group } }
            if let scenes = response.scenes {
                for (entry, scene) in zip(measured, scenes) where scene != nil {
                    cullMetrics[entry.0.assetID]?.scene = scene
                }
            }
            cullGroups = groups
        } catch { self.error = error.localizedDescription }
    }

    struct SimilarFaceGroup: Identifiable {
        let id: Int
        let photos: Set<String>
        let examplePath: String?
    }

    /// Explicit local grouping; names and facial features are never saved.
    func findSimilarCullFaces() async throws -> [SimilarFaceGroup] {
        struct Entry: Decodable { var photo: Int; var face: Int }
        struct Result: Decodable { var groups: [[Entry]] }
        let measured = photos.filter { !(cullMetrics[$0.assetID]?.faces.isEmpty ?? true) }
        guard measured.count >= 2 else { return [] }
        guard measured.count <= 160 else { throw EngineError(message: "本机人物对照一次最多 160 张含人物照片。") }
        let result: Result = try await engine.request("cull-similar-faces", body: ["ids": measured.map(\.assetID)])
        return result.groups.enumerated().compactMap { idx, group in
            let members = Set(group.compactMap { measured.indices.contains($0.photo) ? measured[$0.photo].id : nil })
            guard members.count > 1, let first = group.first, measured.indices.contains(first.photo) else { return nil }
            let chosen = measured[first.photo]
            let faces = cullMetrics[chosen.assetID]?.faces ?? []
            let path = faces.indices.contains(first.face) ? faces[first.face].crop : nil
            return SimilarFaceGroup(id: idx, photos: members, examplePath: path)
        }
    }

    /// The user explicitly approves the visible group. Only apply unchanged targets.
    func alignCullSkin(sample: PhotoRecord, targets: [PhotoRecord]) {
        let candidates = targets.filter { $0.id != sample.id && !$0.isMissing && !$0.excluded }
        guard !controlsBlocked, !candidates.isEmpty, candidates.count <= 60 else { return }
        guard photos.first(where: { $0.id == sample.id })?.snapshot == sample.snapshot else { return }
        let album = currentAlbumID
        batchWorking = true
        status = "正在匹配所选照片的肤色"
        batchTask = Task {
            defer { batchWorking = false; batchTask = nil }
            do {
                struct Change: Decodable {
                    let id: String
                    let params: AdjustmentParameters
                    let preview: String
                }
                struct Result: Decodable { let changes: [Change]; let skipped: [String] }
                func body(_ p: PhotoRecord) throws -> [String: Any] {
                    ["id": p.assetID, "params": try EngineClient.object(p.parameters),
                     "quality": try EngineClient.object(p.quality)]
                }
                let result: Result = try await engine.request("cull-skin-group", body: [
                    "sample": try body(sample), "targets": try candidates.map(body)])
                guard !Task.isCancelled, currentAlbumID == album,
                      photos.first(where: { $0.id == sample.id })?.snapshot == sample.snapshot else { return }
                var before: [String: EditSnapshot] = [:]
                for change in result.changes {
                    guard var proposed = candidates.first(where: { $0.assetID == change.id }) else { continue }
                    let previous = proposed.snapshot
                    proposed.parameters = change.params
                    proposed.previewPath = change.preview
                    proposed.lookName = "样张肤色匹配"
                    proposed.notes = ["只匹配脸部肤色，保留原来的明暗、取景和纹理"]
                    if commitPrepared(proposed, expected: previous) { before[proposed.id] = previous }
                }
                recordChange("统一所选照片肤色", before: before)
                status = "肤色匹配 \(before.count) 张，保留 \(candidates.count - before.count) 张"
            } catch { status = error.localizedDescription }
        }
    }

    /// 用户确认后才写标记；手动标过的照片不动，什么都不删除。
    func applyCull(_ decisions: [String: Bool]) {
        for i in photos.indices where !photos[i].starred && !photos[i].excluded {
            guard let pick = decisions[photos[i].id] else { continue }
            photos[i].starred = pick; photos[i].excluded = !pick
        }
        syncAlbum()
        let picked = decisions.values.filter { $0 }.count
        status = "已标记：留用 \(picked) 张，排除 \(decisions.count - picked) 张"
    }

    // MARK: 批量比例裁切

    /// 每张取这个比例下最大的框，有人脸时把人脸框进去。有旋转或拉直的照片跳过，留给用户手调。
    func applySmartCrop(ratio: Double) {
        finishEditing()
        let items = targets.filter { Int($0.parameters.rotation) % 360 == 0 && abs($0.parameters.angle) < 0.01 }
        let rotated = targets.count - items.count
        guard !controlsBlocked else { return }
        guard !items.isEmpty else {
            if rotated > 0 { status = "所选照片已有旋转或拉直，已保留构图" }
            return
        }
        batchWorking = true; status = "正在批量裁切"
        batchTask = Task {
            defer { batchWorking = false; batchTask = nil }
            struct Item: Decodable { var id: String; var crop: [Double]?; var reason: String? }
            struct Response: Decodable { var results: [Item] }
            do {
                let flips = Dictionary(items.filter { !$0.parameters.flip.isEmpty }.map { ($0.assetID, $0.parameters.flip) },
                                       uniquingKeysWith: { first, _ in first })
                let response: Response = try await engine.request("smart-crops", body: [
                    "items": items.map(\.assetID), "ratio": ratio, "flips": flips
                ])
                let before = capture(items), ids = Set(items.map(\.id))
                var applied = 0
                for result in response.results {
                    guard let crop = result.crop else { continue }
                    for i in photos.indices where ids.contains(photos[i].id) && photos[i].assetID == result.id {
                        photos[i].parameters.crop = crop
                        photos[i].previewPath = nil
                        applied += 1
                    }
                }
                cropDraft = nil; cropEditing = false; cropAspect = "free"
                if applied > 0 {
                    recordChange("批量裁切", before: before)
                    schedulePreview(); refreshGrid()
                }
                var summary = ["已裁切 \(applied) 张"]
                let faces = response.results.filter { $0.reason == "faces" }.count
                let unavailable = response.results.filter { $0.reason == "unavailable" }.count
                if faces > 0 { summary.append("\(faces) 张人脸放不进所选比例，已保留构图") }
                if rotated > 0 { summary.append("\(rotated) 张有旋转或拉直，已保留构图") }
                if unavailable > 0 { summary.append("\(unavailable) 张原片无法读取") }
                status = summary.joined(separator: "，")
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: 在 Photoshop 中编辑

    func editInPhotoshop() {
        guard let photo = current, !controlsBlocked else { return }
        var options = ExportOptions(); options.format = "psd"; options.subfolder = "Photoshop"
        Task {
            guard let path = await performExport(items: [photo], options: options).first else { return }
            openInPhotoshop(path)
        }
    }
}
