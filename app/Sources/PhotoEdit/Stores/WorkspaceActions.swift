import AppKit

extension WorkspaceStore {
    /// 一批算几张：首屏正好 6 格，后台补齐和「展开全部」也按这个粒度分批。
    static let styleTileBatch = 6

    /// 首屏只算看得见的 6 款：先问推荐，再按推荐顺序出图。
    /// 之前一次算 34 款要 2 秒多，而首屏只显示 6 格，剩下的时间都是白等。
    func loadStyleTiles() {
        guard !importing, inspectorTab == "adjust", styleFamily != "mine", let photo=current, photo.ready else{return}
        // 这一组首屏已经有了就不重复算；换照片时 tiles 会被清空，自然会重来。
        let headline = styleHeadline(for: styleFamily)
        if styleGuideAssetID == photo.assetID, headline.allSatisfy({ styleTiles[$0] != nil }) { return }
        styleTileTask?.cancel()
        styleFillTask?.cancel()
        styleTileTask=Task {
            await fetchStyleGuide(photo)
            guard !Task.isCancelled else { return }
            await fetchStyleTiles(photo, ids: styleHeadline(for: styleFamily))
        }
    }

    /// 主动展开全部时，把这一组还没算出来的补齐；每批 6 张，边算边显示。
    func ensureStyleTiles(for family: String) {
        guard let photo = current, photo.ready else { return }
        let missing = styleOrder(for: family).map(\.id).filter { styleTiles[$0] == nil }
        guard !missing.isEmpty else { return }
        styleFillTask?.cancel()
        styleFillTask = Task {
            var index = 0
            while index < missing.count {
                if Task.isCancelled { return }
                let batch = Array(missing[index..<min(index + Self.styleTileBatch, missing.count)])
                await fetchStyleTiles(photo, ids: batch)
                index += batch.count
            }
        }
    }

    private func fetchStyleGuide(_ photo: PhotoRecord) async {
        guard styleGuideAssetID != photo.assetID else { return }
        do {
            let guide: StyleGuide = try await engine.request("style-recommend", body: ["id": photo.assetID])
            guard !Task.isCancelled, current?.assetID == photo.assetID else { return }
            styleGuide = guide; styleGuideAssetID = photo.assetID
        } catch {
            // 推荐只是锦上添花；失败就按默认顺序，不打扰用户。
        }
    }

    private func fetchStyleTiles(_ photo: PhotoRecord, ids: [String]) async {
        let missing = ids.filter { styleTiles[$0] == nil }
        guard !missing.isEmpty else { return }
        do {
            struct Tiles: Decodable { var tiles: [String: String] }
            let result: Tiles = try await engine.request("style-tiles", body: ["id": photo.assetID, "ids": missing])
            guard !Task.isCancelled, current?.assetID == photo.assetID else { return }
            styleTiles.merge(result.tiles) { _, new in new }
        } catch {
            if !Task.isCancelled { status = "风格缩略图未就绪，可直接点击试用" }
        }
    }

    /// 展示顺序：推荐的 6 款在前，其余沿用引擎原顺序，一款都不少。
    func styleOrder(for family: String) -> [StylePreset] {
        let group: [StylePreset]
        switch family {
        case "recommended":
            group = styles
        case "natural", "creative":
            group = styles.filter { $0.family == family }
        default:
            group = styles.filter { $0.category == family }
        }
        guard let guide = currentStyleGuide else {
            if family == "recommended" {
                let fallback = ["smart", "clean", "portra", "event_neutral", "bluehour", "studio_product"]
                let index = Dictionary(uniqueKeysWithValues: fallback.enumerated().map { ($0.element, $0.offset) })
                return group.filter { index[$0.id] != nil }.sorted { index[$0.id, default: 0] < index[$1.id, default: 0] }
            }
            return group
        }
        let byID = Dictionary(uniqueKeysWithValues: group.map { ($0.id, $0) })
        let head = guide.ids(family).compactMap { byID[$0] }
        guard !head.isEmpty else { return group }
        if family == "recommended" { return Array(head.prefix(Self.styleTileBatch)) }
        let picked = Set(head.map(\.id))
        return head + group.filter { !picked.contains($0.id) }
    }

    /// 首屏那几款，缩略图也先只算这些。
    func styleHeadline(for family: String) -> [String] {
        styleOrder(for: family).prefix(Self.styleTileBatch).map(\.id)
    }

    var currentStyleGuide: StyleGuide? {
        styleGuideAssetID == current?.assetID ? styleGuide : nil
    }

    func applyStyle(_ style: String) {
        runPhotoOperation(.style(style), items: targets,
            label: "应用\(styles.first(where: { $0.id == style })?.title ?? "风格")")
    }

    /// 一键复原：照片换回导入时的原图，调色、移除杂物、AI 生成版本、画质全部去掉；记成一步，可以撤销找回。
    func resetToOriginal() {
        finishEditing()
        let items = targets
        guard !items.isEmpty, !controlsBlocked else { return }
        let before = capture(items)
        clearRepairSelection(); localRegion = nil; overlay = ""; versionPreview = nil
        portraitStudioOverlayPath = nil; portraitStudioError = nil
        for i in photos.indices where items.contains(where: { $0.id == photos[i].id }) {
            photos[i].assetID = photos[i].imported.id
            photos[i].parameters = AdjustmentParameters()
            photos[i].operations = []
            photos[i].quality = QualitySettings()
            photos[i].lookName = "原图"; photos[i].notes = []
            photos[i].previewPath = nil
        }
        clearAnalysis("复原原图"); styleTiles = [:]
        recordChange("复原原图", before: before)
        status = items.count > 1 ? "已复原 \(items.count) 张，可撤销" : "已复原，可撤销"
        schedulePreview(); refreshGrid(); loadStyleTiles(); loadAnalysis()
    }

    /// 当前照片的调整里能带给别的照片的部分。
    func currentStyleParameters() -> AdjustmentParameters? {
        finishEditing()
        guard let photo = current else { return nil }
        var params = photo.parameters
        params.rotation = 0; params.angle = 0; params.rotationExpanded = false; params.flip = ""; params.crop = nil
        params.regions = [:]  // 参考图反推的区域目标色属于原照片，不随风格带走
        params.manualMasks = [:]
        params.local = params.local.filter { !$0.key.hasPrefix("selection-") }
        return params
    }

    func saveMyStyle(named customName: String? = nil) {
        guard let params = currentStyleParameters() else { return }
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = trimmed.isEmpty ? "我的风格 \(myStyles.count + 1)" : trimmed
        myStyles.append(MyStyle(name: name, parameters: params))
        status = "已存为\(name)"
    }

    func applyMyStyle(_ style: MyStyle) {
        runPhotoOperation(.personalStyle(style.parameters, name: style.name),
                          items: targets, label: "应用" + style.name)
    }

    /// 「自动」：取智能自然的建议值，只覆盖这一组（光线或颜色）的细项。
    func autoAdjust(_ group: String) {
        guard let photo = current, photo.ready else { return }
        Task {
            do {
                let result: SmartResponse = try await engine.request("smart", body: ["id": photo.assetID, "style": "smart",
                    "quality": try EngineClient.object(photo.quality)])
                guard current?.id == photo.id, current?.parameters == photo.parameters else { return }
                let s = result.params
                change(group == "light" ? "自动光线" : "自动颜色") {
                    if group == "light" {
                        $0.exposure = s.exposure; $0.contrast = s.contrast; $0.highlights = s.highlights
                        $0.shadows = s.shadows; $0.blackWhite = s.blackWhite; $0.whites = 0; $0.blacks = 0; $0.light = 0
                    } else {
                        $0.saturation = s.saturation; $0.temperature = s.temperature; $0.tint = s.tint; $0.vibrance = 0
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    /// 在照片上点一下，选中所在区域；没有把握时不选。
    func pickRegion(x: Double, y: Double) {
        guard let photo = current, photo.ready, !showOriginal else { return }
        let geometry = photo.parameters.geometryAdjustment
        localPickTask?.cancel()
        localPickTask = Task {
            do {
                struct Picked: Decodable { var region: String }
                let result: Picked = try await engine.request("region-at", body: [
                    "id": photo.assetID, "x": x, "y": y, "params": try EngineClient.object(geometry)
                ])
                guard !Task.isCancelled, current?.id == photo.id, current?.assetID == photo.assetID,
                      current?.parameters.geometryAdjustment == geometry, inspectorTab == "adjust", !showOriginal else { return }
                if result.region.isEmpty { status = "这里没有可单独调整的区域" }
                else { selectLocalRegion(result.region) }
            } catch {
                if !Task.isCancelled, current?.id == photo.id { status = "点选未完成，请重试" }
            }
        }
    }

    /// 选中局部区域：照片上常驻一圈细轮廓（不遮挡颜色），整片染色只在点「显示选区」时出现。
    func selectLocalRegion(_ region: String?) {
        localPickTask?.cancel()
        localOutlineTask?.cancel()
        if region != nil { portraitEditingPhotoID = nil; stopSharpDetail() }
        localRegion = region; localOutline = nil
        showLocalOverlay(nil)
        if region != nil && analysis == nil { loadAnalysis() }
        guard let region, let photo = current else { return }
        localOutlineTask = Task {
            struct Outline: Decodable { var outline: String }
            do {
                let result: Outline = try await engine.request("region-outline", body: ["id": photo.assetID,
                    "params": try EngineClient.object(photo.parameters), "name": region])
                guard !Task.isCancelled, current?.id == photo.id, current?.assetID == photo.assetID,
                      current?.parameters.geometryAdjustment == photo.parameters.geometryAdjustment,
                      localRegion == region else { return }
                localOutline = result.outline
            } catch {
                if !Task.isCancelled, current?.id == photo.id, localRegion == region {
                    status = "选区轮廓暂不可用，可点「显示选区」查看"
                }
            }
        }
    }

    func showLocalOverlay(_ region: String?) {
        overlayPreviewTask?.cancel(); overlayPreviewTask = nil
        overlay = region ?? ""; manualOverlay = nil
        guard let region, let photo = current,
              region.hasPrefix("selection-") || ["face-light", "face-spots", "face-balance"].contains(region)
                  || photo.parameters.hasGeometry else { return }
        overlayPreviewTask = Task {
            do {
                struct Result: Decodable { var overlay: String }
                let result: Result = try await engine.request("manual-mask-overlay", body: ["id": photo.assetID,
                    "params": try EngineClient.object(photo.parameters), "name": region])
                guard !Task.isCancelled, current?.assetID == photo.assetID, current?.parameters == photo.parameters, overlay == region else { return }
                manualOverlay = result.overlay
            } catch { if !Task.isCancelled && overlay == region { self.error = error.localizedDescription } }
        }
    }

    func match() {
        guard !references.isEmpty else { return }
        runPhotoOperation(.match(references: references.map(\.id), scopes: referenceScopes, only: matchOnly),
                          items: targets, label: "参考图匹配")
    }

    // MARK: 参考图：加、删、改学习范围都进 ⌘Z。
    // 以前这三件事只改内存里的列表，按 ⌘Z 撤不到，删错了只能重新导入。

    var referenceState: ReferenceState {
        ReferenceState(references: references, scopes: referenceScopes, only: matchOnly)
    }

    func restoreReferenceState(_ state: ReferenceState) {
        references = state.references
        referenceScopes = state.scopes
        matchOnly = state.only
    }

    /// 记一条只改参考图的改动；前后一模一样就不记，免得 ⌘Z 按了没反应。
    func recordReferenceChange(_ label: String, before: ReferenceState) {
        let after = referenceState
        guard before != after else { return }
        var change = WorkspaceChange(label: label, before: [:], after: [:])
        change.referenceBefore = before
        change.referenceAfter = after
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        redoChanges.removeAll()
    }

    func removeReference(_ id: String) {
        guard references.contains(where: { $0.id == id }) else { return }
        let before = referenceState
        references.removeAll { $0.id == id }
        referenceScopes[id] = nil
        recordReferenceChange("移除参考图", before: before)
        status = "已移除参考图 · ⌘Z 可以找回"
    }

    func setReferenceScope(_ id: String, _ scope: String) {
        guard referenceScopes[id] ?? "all" != scope else { return }
        let before = referenceState
        referenceScopes[id] = scope
        recordReferenceChange(scope == "all" ? "学习范围改为整张" : "学习范围改为只调\(RegionNames.title(scope))", before: before)
    }

    func setMatchOnly(_ scope: String) {
        guard matchOnly != scope else { return }
        let before = referenceState
        matchOnly = scope
        recordReferenceChange(scope == "all" ? "匹配改为整张照片" : "匹配改为只调\(RegionNames.title(scope))", before: before)
    }

    func refreshGrid() {
        guard grid else { return }
        let ids = included.filter { !$0.parameters.isOriginalLook || $0.quality != QualitySettings() }.map(\.id)
        Task {
            for id in ids {
                guard let photo = photos.first(where: { $0.id == id }), photo.ready, photo.previewPath == nil else { continue }
                do {
                    let result: PreviewResponse = try await engine.request("preview", body: ["id": photo.assetID, "params": try EngineClient.object(photo.parameters), "quality": try EngineClient.object(photo.quality)])
                    if let i = photos.firstIndex(where: { $0.id == id }), photos[i].parameters == photo.parameters,
                       photos[i].quality == photo.quality, photos[i].assetID == photo.assetID {
                        photos[i].previewPath = result.preview
                        if photos[i].parameters.autoDehaze == true { photos[i].parameters.dehazeAmt = result.dehazeAmt }
                    }
                } catch { self.error = error.localizedDescription; return }
            }
        }
    }

}
