import Foundation

extension WorkspaceStore {
    func handleBatchToneRequest(_ message: String) -> Bool {
        guard photos.count > 1, let source = current, !source.excluded, !source.isMissing,
              let request = BatchToneRequest.interpret(message) else { return false }
        finishEditing()
        chatDraft = ""
        chatMessages.append(ChatMessage(role: "user", text: message))
        switch request {
        case .useSample(let scope):
            proposeBatchToneSync(from: source, scope: scope)
        case .chooseSample(let scope):
            let candidates = scope == .selection ? selected : included
            let available = candidates.filter { !$0.isMissing }
            let overview = BatchToneOverview(total: candidates.count,
                selected: candidates.filter { selectedIDs.contains($0.id) }.count,
                adjusted: candidates.filter { $0.parameters.hasColorAdjustments }.count,
                unavailable: candidates.count - available.count)
            let card = BatchToneCard(sourcePhotoID: source.id, sourceName: source.imported.name,
                sourceParams: source.parameters, fitIDs: [], mismatchItems: [],
                state: "chooseSample", scope: scope, overview: overview, overviewPending: true,
                albumID: currentAlbumID, sourceAssetID: source.assetID)
            let message = ChatMessage(role: "assistant",
                text: "要先给这批照片做一个新方向，还是沿用「\(source.imported.name)」的调色？",
                batchTone: card)
            chatMessages.append(message)
            let album = currentAlbumID
            batchToneOverviewTask = Task {
                await loadBatchToneOverview(messageID: message.id, album: album, candidates: available)
            }
        case .ambiguousScope:
            chatMessages.append(ChatMessage(role: "assistant",
                text: "这句话里包含排除或另一个操作。可以先选好要套用的照片，再说「把样张色调套到所选照片」。本次照片保持原样。"))
        }
        syncAlbum()
        return true
    }

    private func loadBatchToneOverview(messageID: UUID, album: String?, candidates: [PhotoRecord]) async {
        struct Scene: Decodable { let scene: String; let count: Int; let assetId: String }
        struct Response: Decodable { let scenes: [Scene]; let skipped: Int }
        let response: Response? = try? await engine.request("batch-tone-overview", body: ["ids": candidates.map(\.assetID)])
        guard !Task.isCancelled, currentAlbumID == album,
              let i = chatMessages.firstIndex(where: { $0.id == messageID }),
              var card = chatMessages[i].batchTone, card.state == "chooseSample" else { return }
        card.overviewPending = false
        if let response {
            card.overview?.scenes = Dictionary(response.scenes.map { ($0.scene, $0.count) }, uniquingKeysWith: { first, _ in first })
            card.overview?.unavailable += response.skipped
            card.representatives = response.scenes.compactMap { item in
                candidates.first(where: { $0.assetID == item.assetId }).map { photo in
                    BatchToneRepresentative(id: photo.id, assetID: photo.assetID, name: photo.imported.name,
                        scene: item.scene, count: item.count, thumbnail: photo.imported.thumbnail)
                }
            }
        }
        chatMessages[i].batchTone = card
    }

    func chooseBatchToneSample(messageID: UUID, makeNew: Bool, representativeID: String? = nil) {
        guard !chatting, !controlsBlocked, !makeNew || (assistantReady && visionEnabled),
              let i = chatMessages.firstIndex(where: { $0.id == messageID }),
              let card = chatMessages[i].batchTone, card.state == "chooseSample",
              currentAlbumID == card.albumID else { return }
        let choice = representativeID ?? (makeNew ? card.representatives.first?.id : nil)
        let source: PhotoRecord?
        if let choice, let representative = card.representatives.first(where: { $0.id == choice }) {
            source = photos.first { $0.id == representative.id && $0.assetID == representative.assetID && !$0.excluded && !$0.isMissing }
        } else { source = batchToneSource(card) }
        guard let source else { return }
        selectPhoto(source.id, modifiers: [])
        grid = false
        chatMessages.remove(at: i)
        if makeNew {
            sendAssistant("给这张照片两个可直接对比的调色方向，保留已有的裁切和局部调整。",
                          items: [source], overview: card.overview, sampleScope: card.scope)
        } else {
            proposeBatchToneSync(from: source, scope: card.scope)
        }
    }

    func proposeBatchToneSync(from source: PhotoRecord, scope: BatchToneScope = .album) {
        guard !chatting, !controlsBlocked, !source.excluded, !source.isMissing else { return }
        let pool = scope == .selection ? selected : included
        let others = pool.filter { $0.id != source.id && !$0.isMissing }
        guard !others.isEmpty else {
            chatMessages.append(ChatMessage(role: "assistant", text: scope == .selection
                ? "所选范围里只有样张。请同时选中要套用的其他照片。"
                : "当前图集里没有其他可同步的照片。"))
            syncAlbum()
            return
        }
        finishEditing()
        let album = currentAlbumID
        let omitted = pool.filter { $0.id != source.id && $0.isMissing }.count
        chatting = true; assistantApplying = true; assistantCancellationRequested = false
        assistantPhase = "正在检查 \(scope.title)中 \(others.count) 张照片"
        assistantTask = Task {
            defer { finishBatchToneTask() }
            do {
                struct FitItem: Decodable { let id: String; let fit: Bool; let reason: String }
                struct FitResponse: Decodable { let results: [FitItem] }
                let response: FitResponse = try await engine.request("batch-tone-check", body: [
                    "source_id": source.assetID, "target_ids": others.map(\.assetID)
                ])
                guard !Task.isCancelled, !assistantCancellationRequested, currentAlbumID == album else { return }
                let fits = Dictionary(response.results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var fitIDs: [String] = [], mismatches: [BatchToneMismatch] = []
                for photo in others {
                    let result = fits[photo.assetID]
                    let reason: String
                    if Self.copyToneParameters(from: .init(), onto: photo.parameters) != photo.parameters {
                        reason = "已有全局调色，建议保留"
                    } else if result?.fit == true {
                        fitIDs.append(photo.id)
                        continue
                    } else if let result, !result.reason.isEmpty { reason = result.reason }
                    else { reason = "场景检查未完成" }
                    mismatches.append(BatchToneMismatch(id: photo.id, name: photo.imported.name,
                        thumbnail: photo.imported.thumbnail, reason: reason))
                }
                let card = BatchToneCard(sourcePhotoID: source.id, sourceName: source.imported.name,
                    sourceParams: source.parameters, fitIDs: fitIDs, mismatchItems: mismatches,
                    scope: scope, albumID: album, sourceAssetID: source.assetID, targetStates: capture(others))
                let unavailable = omitted == 0 ? "" : " · \(omitted) 张原图缺失"
                chatMessages.append(ChatMessage(role: "assistant",
                    text: "样张「\(source.imported.name)」\n\(scope.title)内有 \(fitIDs.count) 张可直接套用，\(mismatches.count) 张建议保留原调色。\(unavailable)\n套用时保留各自的裁切、局部参数和蒙版。",
                    batchTone: card))
                syncAlbum()
            } catch {
                guard !Task.isCancelled, !assistantCancellationRequested, currentAlbumID == album else { return }
                chatMessages.append(ChatMessage(role: "assistant", text: "场景检查没有完成：\(error.localizedDescription)"))
                syncAlbum()
            }
        }
    }

    func dismissBatchTone(messageID: UUID) {
        guard let index = chatMessages.firstIndex(where: { $0.id == messageID }) else { return }
        chatMessages[index].batchTone?.state = "dismissed"
    }

    func executeBatchToneSync(messageID: UUID, includeMismatch: Bool = false, retry: Bool = false) {
        guard !chatting, !controlsBlocked,
              let index = chatMessages.firstIndex(where: { $0.id == messageID }),
              var card = chatMessages[index].batchTone,
              card.state == (retry ? "done" : "proposed"), !chatMessages[index].wasUndone else { return }
        guard let source = batchToneSource(card) else {
            status = "样张已更换或移除，请重新确认同步范围"
            return
        }
        finishEditing()
        let ids: [String]
        if retry {
            ids = card.issues.filter { $0.retrySnapshot != nil }.map(\.id)
        } else {
            ids = card.fitIDs + (includeMismatch && card.scope != .similar ? card.mismatchItems.map(\.id) : [])
        }
        guard !ids.isEmpty else { return }
        let expected = retry
            ? Dictionary(uniqueKeysWithValues: card.issues.compactMap { issue in issue.retrySnapshot.map { (issue.id, $0) } })
            : card.targetStates
        let byID = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        let names = Dictionary(card.mismatchItems.map { ($0.id, $0.name) } + card.issues.map { ($0.id, $0.name) },
                               uniquingKeysWith: { first, _ in first })
        var issues = card.issues.filter { !ids.contains($0.id) }
        let targets = ids.compactMap { id -> PhotoRecord? in
            guard let photo = byID[id], !photo.excluded, !photo.isMissing, expected[id] == photo.snapshot else {
                issues.append(BatchToneIssue(id: id, name: byID[id]?.imported.name ?? names[id] ?? "原图",
                                            reason: "照片已修改或移出范围，跳过"))
                return nil
            }
            return photo
        }
        let previousState = card.state
        let previousCard = card
        let previousChangeID = chatMessages[index].changeID
        chatMessages[index].batchTone?.state = "applying"
        chatting = true; assistantApplying = true; assistantCancellationRequested = false
        assistantPhase = "正在匹配 \(targets.count) 张照片的曝光"
        assistantTask = Task {
            defer {
                if let i = chatMessages.firstIndex(where: { $0.id == messageID }),
                   chatMessages[i].batchTone?.state == "applying" {
                    chatMessages[i].batchTone?.state = previousState
                }
                finishBatchToneTask()
            }
            let tone = targets.map { Self.copyToneParameters(from: card.sourceParams, onto: $0.parameters) }
            let match = await batchToneExposure(source: source, sourceParams: card.sourceParams, targets: targets, tone: tone)
            let deferPreviews = targets.count > 6
            var prepared: [(PhotoRecord, PhotoRecord, Bool, String?)] = []
            for (offset, photo) in targets.enumerated() {
                guard !Task.isCancelled, !assistantCancellationRequested, batchToneSource(card) != nil else { return }
                var params = tone[offset]
                let exposure = match.exposure[photo.assetID]
                if let exposure { params.exposure = exposure }
                let issue = exposure == nil ? match.failures[photo.assetID] ?? "本次未匹配曝光" : nil
                var updated = photo
                if params != photo.parameters {
                    updated = prepareParameters(params, name: "统一色调",
                        notes: [issue == nil ? "按场景校正曝光" : "未匹配曝光"], on: photo)
                    if !deferPreviews || photo.id == currentID || issue != nil {
                        assistantPhase = "正在预览 \(offset + 1)/\(targets.count) · \(photo.imported.name)"
                        do {
                            let result: PreviewResponse = try await engine.request("preview", body: [
                                "id": photo.assetID, "params": try EngineClient.object(params),
                                "quality": try EngineClient.object(photo.quality)
                            ])
                            updated.previewPath = result.preview
                            updated.ready = true
                            if updated.parameters.autoDehaze == true { updated.parameters.dehazeAmt = result.dehazeAmt }
                        } catch {
                            let reason = FileManager.default.fileExists(atPath: photo.imported.path)
                                ? error.localizedDescription : "找不到原片。请放回原位置后重试"
                            issues.append(BatchToneIssue(id: photo.id, name: photo.imported.name,
                                reason: reason, retrySnapshot: photo.snapshot))
                            continue
                        }
                    }
                }
                prepared.append((photo, updated, exposure != nil, issue))
            }
            guard !Task.isCancelled, !assistantCancellationRequested, batchToneSource(card) != nil,
                  let i = chatMessages.firstIndex(where: { $0.id == messageID }) else { return }
            var before: [String: EditSnapshot] = [:]
            for (photo, updated, matched, issue) in prepared {
                guard let current = photos.first(where: { $0.id == photo.id }), !current.excluded, !current.isMissing,
                      current.snapshot == photo.snapshot else {
                    issues.append(BatchToneIssue(id: photo.id, name: photo.imported.name, reason: "等待期间已有改动，跳过"))
                    continue
                }
                if updated.snapshot != photo.snapshot, commitPrepared(updated, expected: photo.snapshot) {
                    before[photo.id] = photo.snapshot
                    card.appliedIDs.insert(photo.id)
                }
                if matched { card.matchedIDs.insert(photo.id) }
                if let issue {
                    issues.append(BatchToneIssue(id: photo.id, name: photo.imported.name,
                        reason: issue, retrySnapshot: updated.snapshot))
                }
            }
            let label = retry ? "重试批量色调" : "统一色调"
            card.state = "done"
            card.issues = issues
            card.appliedCount = card.appliedIDs.count
            card.exposureMatchedCount = card.matchedIDs.intersection(card.appliedIDs).count
            var changeID = recordChange("\(label)（\(before.count) 张）", before: before)
            if retry, let recordedID = changeID {
                if let previousChangeID, mergeBatchToneRetry(previousChangeID: previousChangeID, retryID: recordedID) {
                    changeID = previousChangeID
                    if let last = undoChanges.indices.last { undoChanges[last].batchToneRetry?.after = card }
                } else if let last = undoChanges.indices.last {
                    undoChanges[last].batchToneRetry = BatchToneRetryHistory(messageID: messageID,
                        previousChangeID: previousChangeID, before: previousCard, after: card)
                }
            }
            chatMessages[i].batchTone = card
            if let changeID { chatMessages[i].changeID = changeID }
            chatMessages[i].notes = card.resultNotes
            status = card.resultSummary
            syncAlbum()
        }
    }

    private func mergeBatchToneRetry(previousChangeID: UUID, retryID: UUID) -> Bool {
        guard undoChanges.count >= 2, let retry = undoChanges.last, retry.id == retryID else { return false }
        let index = undoChanges.count - 2
        var previous = undoChanges[index]
        guard previous.id == previousChangeID else { return false }
        if let oldStep = previous.stepID, let newStep = retry.stepID {
            guard albumSteps.count >= 2, albumSteps.last?.id == newStep,
                  albumSteps[albumSteps.count - 2].id == oldStep else { return false }
        } else if previous.stepID != nil || retry.stepID != nil {
            return false
        }

        // 相邻的重试沿用第一次写入前的参数。若中间有手调，则保留原来的撤销顺序。
        previous.before.merge(retry.before) { original, _ in original }
        previous.after.merge(retry.after) { _, latest in latest }
        let operation = previous.batchToneRetry == nil ? "统一色调" : "重试批量色调"
        previous.label = "\(operation)（\(previous.after.count) 张）"
        if retry.stepID != nil, let last = albumSteps.last {
            albumSteps.removeLast()
            albumSteps[albumSteps.count - 1].states.merge(last.states) { _, latest in latest }
            albumSteps[albumSteps.count - 1].label = previous.label
            activeStepID = previous.stepID
        }
        undoChanges.removeLast()
        undoChanges[index] = previous
        return true
    }

    func restoreBatchToneRetry(_ change: WorkspaceChange, undoing: Bool) {
        guard let history = change.batchToneRetry,
              let index = chatMessages.firstIndex(where: { $0.id == history.messageID }) else { return }
        let card = undoing ? history.before : history.after
        chatMessages[index].batchTone = card
        chatMessages[index].changeID = undoing ? history.previousChangeID : change.id
        chatMessages[index].notes = card.resultNotes
        chatMessages[index].wasUndone = false
    }

    private func batchToneSource(_ card: BatchToneCard) -> PhotoRecord? {
        guard currentAlbumID == card.albumID else { return nil }
        return photos.first { $0.id == card.sourcePhotoID && $0.assetID == card.sourceAssetID && !$0.excluded && !$0.isMissing }
    }

    private func finishBatchToneTask() {
        chatting = false; assistantApplying = false; assistantTask = nil; assistantPhase = ""
    }

    private func batchToneExposure(source: PhotoRecord, sourceParams: AdjustmentParameters, targets: [PhotoRecord],
                                   tone: [AdjustmentParameters]) async -> (exposure: [String: Double], failures: [String: String]) {
        guard !targets.isEmpty else { return ([:], [:]) }
        struct Matched: Decodable { let id: String; let exposure: Double }
        struct Failure: Decodable { let id: String; let error: String }
        struct MatchResponse: Decodable { let results: [Matched]; let failed: [Failure]? }
        do {
            let reference: [String: Any] = ["id": source.assetID, "params": try EngineClient.object(sourceParams),
                                           "correction": "scene"]
            let items: [[String: Any]] = try zip(targets, tone).map { photo, parameters in
                ["id": photo.assetID, "params": try EngineClient.object(parameters)]
            }
            let result: MatchResponse = try await engine.request("match-exposure", body: [
                "reference": reference, "items": items, "allow_partial": true
            ])
            return (Dictionary(result.results.map { ($0.id, $0.exposure) }, uniquingKeysWith: { first, _ in first }),
                    Dictionary((result.failed ?? []).map { ($0.id, $0.error) }, uniquingKeysWith: { first, _ in first }))
        } catch {
            return ([:], Dictionary(uniqueKeysWithValues: targets.map { ($0.assetID, error.localizedDescription) }))
        }
    }

    /// 只同步色调/光影/HSL/色轮/清晰度/质感/人像风格参数，保留目标照片自己的裁切、旋转、选区和修补。
    private static func copyToneParameters(from src: AdjustmentParameters, onto dst: AdjustmentParameters) -> AdjustmentParameters {
        var out = dst
        out.dehazeAmt = src.dehazeAmt; out.autoDehaze = src.autoDehaze
        out.blackWhite = src.blackWhite; out.contrast = src.contrast; out.exposure = src.exposure
        out.saturation = src.saturation; out.temperature = src.temperature; out.tint = src.tint
        out.whiteBalanceVersion = src.whiteBalanceVersion; out.colorDensity = src.colorDensity
        out.highlightRollOff = src.highlightRollOff; out.lutId = src.lutId; out.lutStrength = src.lutStrength
        out.highlights = src.highlights; out.shadows = src.shadows; out.effectStrength = src.effectStrength
        out.shadowHue = src.shadowHue; out.shadowChroma = src.shadowChroma
        out.highlightHue = src.highlightHue; out.highlightChroma = src.highlightChroma
        out.midtoneHue = src.midtoneHue; out.midtoneChroma = src.midtoneChroma
        out.colorBalance = src.colorBalance; out.clarity = src.clarity; out.fade = src.fade
        out.skinProtect = src.skinProtect
        out.whites = src.whites; out.blacks = src.blacks; out.light = src.light
        out.vibrance = src.vibrance; out.texture = src.texture; out.hsl = src.hsl
        out.curves = src.curves
        out.sharpenAmount = src.sharpenAmount; out.sharpenRadius = src.sharpenRadius
        out.sharpenDetail = src.sharpenDetail; out.sharpenMask = src.sharpenMask
        out.enabled = src.enabled
        out.enabled["portrait"] = dst.enabled["portrait"]
        return out
    }

}
