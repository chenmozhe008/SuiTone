import AppKit
import UniformTypeIdentifiers

enum ImageEditIntent: Equatable {
    case repaint, layers

    /// 只准备草稿，不会提交、扣费，也不把画面发送到大模型。
    static func parse(_ message: String) -> Self? {
        let s = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !["不要", "不用", "别", "先不", "建议", "怎么", "如何", "?", "？", "don't", "do not", "advice", "how to"].contains(where: s.contains)
        else { return nil }
        if ["拆层", "分层", "拆成图层", "拆开图层", "分离主体", "人物和背景分开", "split into layers", "separate layers"].contains(where: s.contains) {
            return .layers
        }
        if ["重画", "重绘", "重新画", "换背景", "替换背景", "背景换", "背景改成", "背景替换", "换个背景", "redraw", "repaint", "replace the background", "change background"].contains(where: s.contains) { return .repaint }
        return nil
    }
}

struct LayerTone: Codable, Equatable, Sendable {
    var exposure = 0.0
    var contrast = 0.0
    var temperature = 0.0
    var saturation = 1.0

    /// 单层只接受无歧义的本机指令；范围不明时不转回全图助手。
    func applying(_ message: String, name: String) -> Self? {
        var text = message.lowercased().filter { !$0.isWhitespace && !"。，、！,;；!".contains($0) }
        for prefix in ["请", "帮我", "只", "给", "把", name, String(name.dropLast()), "这一层", "这层", "稍微", "再"] where !prefix.isEmpty && text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasSuffix("一点") { text.removeLast(2) }
        var result = self
        switch text {
        case "提亮", "调亮", "亮", "亮点", "变亮", "曝光高", "brighter", "brighten":
            result.exposure = min(2, exposure + 0.25)
        case "压暗", "暗", "变暗", "调暗", "darken", "darker":
            result.exposure = max(-2, exposure - 0.25)
        case "暖", "调暖", "变暖", "暖色", "色温暖", "warmer":
            result.temperature = min(1, temperature + 0.1)
        case "冷", "调冷", "变冷", "色温冷", "cooler":
            result.temperature = max(-1, temperature - 0.1)
        case "饱和度高", "增加饱和度", "鲜艳", "加饱和度", "moresaturated":
            result.saturation = min(2, saturation + 0.1)
        case "降低饱和度", "饱和度低", "淡", "减饱和度", "lesssaturated":
            result.saturation = max(0, saturation - 0.1)
        case "对比度高", "加对比", "增强对比", "增加对比度", "morecontrast":
            result.contrast = min(1, contrast + 0.1)
        case "对比度低", "减少对比", "降低对比度", "lesscontrast":
            result.contrast = max(-1, contrast - 0.1)
        case "恢复调色", "重置调色": result = Self()
        default: return nil
        }
        return result
    }
}

struct EditableLayer: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var isBackground: Bool
    var x = 0.0, y = 0.0, scale = 1.0
    var visible = true
    var params = LayerTone()
    var bounds = [0.0, 0.0, 1.0, 1.0]

    var rect: CGRect {
        guard bounds.count == 4 else { return .zero }
        let w = (bounds[2] - bounds[0]) * scale, h = (bounds[3] - bounds[1]) * scale
        return CGRect(x: (bounds[0]+bounds[2]-w)/2+x, y: (bounds[1]+bounds[3]-h)/2+y, width: w, height: h)
    }

    mutating func move(dx: Double, dy: Double) {
        let frame = rect
        // 保留一部分可抓取的像素。单位为画幅比例，窗口大小不影响重放。
        let insetX = min(0.04, frame.width/2), insetY = min(0.04, frame.height/2)
        x = min(1, max(-1, x + min(1-insetX-frame.minX, max(insetX-frame.maxX, dx))))
        y = min(1, max(-1, y + min(1-insetY-frame.minY, max(insetY-frame.maxY, dy))))
    }

    func engineObject() throws -> [String: Any] {
        ["path": path, "x": x, "y": y, "scale": scale, "visible": visible,
         "params": try EngineClient.object(params)]
    }
}

struct LayerRecipe: Codable, Equatable, Sendable {
    var layers: [EditableLayer]
    var shadow = false
    init(paths: [String]) {
        layers = paths.enumerated().map { i, path in
            let name = i == 0 ? "背景层" : (paths.count == 2 ? "主体层" : "对象 \(i) 层")
            return EditableLayer(name: name, path: path, isBackground: i == 0)
        }
    }
    var canDisplay: Bool {
        guard (1...6).contains(layers.count), Set(layers.map(\.id)).count == layers.count else { return false }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SuiTone/generated")
            .resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return layers.allSatisfy {
            let url = URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().standardizedFileURL
            return url.path.hasPrefix(root) && url.pathExtension.lowercased() == "png" &&
                $0.bounds.count == 4 && $0.bounds.allSatisfy { (0...1).contains($0) } &&
                (0.25...2).contains($0.scale) && abs($0.x) <= 1 && abs($0.y) <= 1
        }
    }
}

extension WorkspaceStore {
    var layerRecipe: LayerRecipe? {
        guard let recipe = current?.operations.last?.layerRecipe, recipe.canDisplay else { return nil }
        return recipe
    }
    var activeLayer: EditableLayer? {
        let layers = layerRecipe?.layers ?? []
        return layers.first { $0.id == selectedLayerID } ?? layers.last { $0.visible }
    }
    var scopedLayer: EditableLayer? {
        guard let id = scopedLayerID else { return nil }
        return layerRecipe?.layers.first { $0.id == id && $0.visible }
    }
    var layerCanvasEditable: Bool {
        guard (floatingEditOpen || inspectorTab == "aiedit"), floatingEditLayers, !splitCompare, !showOriginal,
              versionPreview == nil, !grid, activeLayer?.visible == true,
              let params = current?.parameters else { return false }
        return params.crop == nil && params.rotation == 0 && params.angle == 0 && params.flip.isEmpty
    }
    var readyForNB3: Bool { imageService == "gemini" && imageServiceReady && imageModelName == "gemini-nano-banana-3" }

    func openFloatingEdit() {
        guard current != nil, !controlsBlocked else { return }
        finishEditing()
        stopSharpDetail()
        grid = false; splitCompare = false; showOriginal = false; versionPreview = nil
        if !["chat","adjust"].contains(inspectorTab) { inspectorTab = lastMainTab }
        floatingEditOpen = true
        floatingEditLayers = layerRecipe != nil
        layerError = nil
        if !floatingEditLayers {
            beginFloatingSelection()
        }
    }
    func closeFloatingEdit() {
        guard floatingEditOpen else { return }
        endFloatingSelection()
        leaveAIEdit()
        selectionForAI = false
        floatingEditOpen = false; floatingEditLayers = false
        exitLayerScope()
    }
    func beginFloatingSelection() {
        guard !controlsBlocked, floatingEditOpen, !floatingEditLayers else { return }
        showOriginal = false; splitCompare = false; versionPreview = nil
        openAISelection()
        if !supportsJimengSelection && selectionParts.isEmpty { repairTool = "box" }
    }
    func endFloatingSelection() {
        guard selectionForAI else { return }
        finishAnnotationText()
        repairEnabled = false
    }
    func exitLayerScope() { scopedLayerID = nil }
    func setLayerScope(_ layer: EditableLayer) {
        guard layer.visible, !controlsBlocked, !chatting, generationTask == nil else { return }
        finishEditing()
        selectedLayerID = layer.id
        scopedLayerID = scopedLayerID == layer.id ? nil : layer.id
        if scopedLayerID != nil && inspectorTab == "aiedit" {
            inspectorTab = "adjust"
        }
    }
    func routeToFloatingEdit(_ prompt: String, layers: Bool) {
        openFloatingEdit()
        exitLayerScope()
        floatingEditLayers = layers
        aiDraft = prompt
        chatMessages.append(ChatMessage(role: "assistant", text: layers
            ? "已打开分层。可以在本机分离主体和背景，原图不变。"
            : "要求已填入改图小窗。确认位置、模型和参考图后再生成。"))
    }
    func showLayers(_ recipe: LayerRecipe) {
        floatingEditOpen = true; floatingEditLayers = true
        selectedLayerID = recipe.layers.last(where: { $0.visible })?.id
        scopedLayerID = nil
        showOriginal = false; splitCompare = false; versionPreview = nil
    }

    /// 首次拆解以当前画面为基底；后续移动或单层调色只改变栈，保留整图调整和画质设置。
    func prepareLayers(_ recipe: LayerRecipe, on photo: PhotoRecord, first: Bool) async throws -> PhotoRecord {
        struct Composed: Decodable { let path: String; let bounds: [[Double]] }
        guard recipe.canDisplay, recipe.layers.contains(where: \.visible) else {
            throw EngineError(message: "至少保留一个可见图层，并确认图层文件仍在本机。")
        }
        let result: Composed = try await engine.request("layer-compose", body: [
            "layers": try recipe.layers.map { try $0.engineObject() }, "shadow": recipe.shadow])
        var actual = recipe
        guard result.bounds.count == actual.layers.count else { throw EngineError(message: "图层坐标不完整，未改变照片。") }
        for i in actual.layers.indices { actual.layers[i].bounds = result.bounds[i] }
        guard actual.canDisplay else { throw EngineError(message: "图层位置无效，未改变照片。") }
        var prepared = try await prepareOperation(.generated(path: result.path), on: photo)
        if !first && (photo.parameters != prepared.parameters || photo.quality != prepared.quality) {
            prepared.parameters = photo.parameters; prepared.quality = photo.quality
            let preview: PreviewResponse = try await engine.request("preview", body: ["id": prepared.assetID,
                "params": try EngineClient.object(prepared.parameters), "quality": try EngineClient.object(prepared.quality)])
            prepared.previewPath = preview.preview
        }
        prepared.operations[prepared.operations.count-1].layerRecipe = actual
        prepared.notes = ["图层原件保留在本机，可移动、调色和撤销。"]
        prepared.lookName = first ? "分层" : photo.lookName
        return prepared
    }

    func splitLocally() { runLayers(nil, title: "本机分层") }

    /// 退出分层模式：保留当前合成画面为普通照片并清除图层栈，可随时撤销找回，也可重新选择分层方式。
    func exitLayers() {
        guard let i = currentIndex, photos[i].operations.last?.layerRecipe != nil,
              !controlsBlocked, !chatting, generationTask == nil else { return }
        finishEditing()
        exitLayerScope()
        let before = capture([photos[i]])
        photos[i].operations[photos[i].operations.count - 1].layerRecipe = nil
        selectedLayerID = nil
        layerError = nil
        recordChange("退出分层", before: before)
        status = "已退出分层，可撤销"
    }

    func applyLayerTone(_ tone: LayerTone, to id: UUID) {
        // 结束滑动前切换了照片、目标或退出单层模式，不让旧滑块影响新目标。
        guard scopedLayer?.id == id else { return }
        editLayer(id, title: "单层调色") { $0.params = tone }
    }

    func editLayer(_ id: UUID, title: String, _ change: (inout EditableLayer) -> Void) {
        guard var recipe = layerRecipe, let i = recipe.layers.firstIndex(where: { $0.id == id }) else { return }
        let old = recipe
        change(&recipe.layers[i])
        guard recipe != old else { return }
        runLayers(recipe, title: title)
    }

    func deleteLayer(_ id: UUID) {
        guard var recipe = layerRecipe, recipe.layers.count > 1 else { return }
        recipe.layers.removeAll { $0.id == id }
        if !recipe.layers.contains(where: \.visible) { layerError = "先显示另一个图层，再删除这一层。"; return }
        runLayers(recipe, title: "删除图层")
    }

    func flipLocalShadow() {
        guard var recipe = layerRecipe else { return }
        recipe.shadow.toggle()
        runLayers(recipe, title: recipe.shadow ? "本机投影预览" : "移除投影")
    }

    private func runLayers(_ proposed: LayerRecipe?, title: String, fromChat: Bool = false) {
        guard let photo = current, !photo.isMissing, !photo.excluded, !controlsBlocked, !chatting, generationTask == nil else { return }
        finishEditing(); layerError = nil
        let album = currentAlbumID
        let first = proposed == nil
        status = first ? "正在本机分离主体并补全背景…" : "正在合成图层…"
        layerTask = Task {
            defer { layerTask = nil }
            do {
                let recipe: LayerRecipe
                if let proposed { recipe = proposed }
                else {
                    struct Split: Decodable { let paths: [String] }
                    let response: Split = try await engine.request("layer-split", body: ["id": photo.assetID,
                        "params": try EngineClient.object(photo.parameters), "quality": try EngineClient.object(photo.quality)])
                    guard response.paths.count == 2 else { throw EngineError(message: "未识别出独立主体，原图没有改变。") }
                    recipe = LayerRecipe(paths: response.paths)
                }
                try Task.checkCancellation()
                let next = try await prepareLayers(recipe, on: photo, first: first)
                try Task.checkCancellation()
                guard currentID == photo.id, currentAlbumID == album, commitPrepared(next, expected: photo.snapshot) else {
                    throw EngineError(message: "照片或版本已切换，本次结果未采用。")
                }
                let id = recordChange(title, before: [photo.id: photo.snapshot])
                if first, floatingEditOpen { showLayers(recipe) }
                if !recipe.layers.contains(where: { $0.id == scopedLayerID && $0.visible }) { exitLayerScope() }
                if !recipe.layers.contains(where: { $0.id == selectedLayerID && $0.visible }) {
                    selectedLayerID = recipe.layers.last(where: { $0.visible })?.id
                }
                if fromChat {
                    var reply = ChatMessage(role: "assistant", text: "已调整\(scopedLayer?.name ?? "所选图层")，其他图层未变。")
                    reply.changeID = id; chatMessages.append(reply); syncAlbum()
                }
                showOriginal = false; splitCompare = false; versionPreview = nil
                status = "\(title)已完成，可撤销"
            } catch {
                guard currentID == photo.id && currentAlbumID == album else { return }
                layerError = Task.isCancelled ? "已取消，照片未改变。" : error.localizedDescription
                status = "本次编辑没有采用"
                if fromChat { chatMessages.append(ChatMessage(role: "assistant", text: layerError ?? status)) }
            }
        }
    }

    func sendLayerMessage(_ message: String) {
        guard var recipe = layerRecipe, let layer = scopedLayer, let i = recipe.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        chatDraft = ""
        chatMessages.append(ChatMessage(role: "user", text: message))
        guard let params = layer.params.applying(message, name: layer.name) else {
            chatMessages.append(ChatMessage(role: "assistant", text: "没有改动。当前只调\(layer.name)，可以说「提亮一点」「暖一点」「增加对比度」或「降低饱和度」。"))
            syncAlbum(); return
        }
        guard layer.params != params else {
            chatMessages.append(ChatMessage(role: "assistant", text: "这项设置已到限值，图层没有变化。"))
            return
        }
        recipe.layers[i].params = params
        runLayers(recipe, title: "单层调色", fromChat: true)
    }

    /// 过滤掉画布点选自动带入的「标记1」「标记2」占位符，只保留用户真正输入的分层要求文字。
    var layerPromptDraft: String {
        aiDraft
            .replacingOccurrences(of: "标记[0-9]+", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 展开提示不会发送照片；确认按钮校验相同底片、模型和状态后才启动收费服务。
    func submitLayerService(count: Int?, expected: EditSnapshot, expectedID: String) {
        guard let photo = current, photo.id == expectedID, photo.snapshot == expected, readyForNB3,
              !controlsBlocked, !chatting, generationTask == nil,
              (floatingEditOpen || inspectorTab == "aiedit"), floatingEditLayers else { return }
        let extraPrompt = layerPromptDraft
        let prompt: String
        if let count {
            guard count == 0 || (2...6).contains(count) else { return }
            if count == 0 {
                prompt = "Intelligently separate the photo into aligned layers with a clean repaired background." + (extraPrompt.isEmpty ? "" : " \(extraPrompt)")
            } else {
                prompt = "Separate the photo into \(count) aligned layers with a clean repaired background." + (extraPrompt.isEmpty ? "" : " \(extraPrompt)")
            }
        } else {
            guard layerRecipe != nil else { return }
            prompt = "Blend the contact shadows and reflections into this photograph. Preserve all objects, faces, positions, color and framing. Do not add anything."
        }
        exitLayerScope()
        var card = GenerationCard(photoID: photo.id, prompt: prompt)
        card.layerCount = count
        card.imageSize = "2K"; card.background = "auto"
        let message = ChatMessage(role: "assistant", text: count == nil ? "融合光影，将保留分层前的版本。" : "正在准备分层。", generation: card)
        chatMessages.append(message); aiEditMessageID = message.id
        startGeneration(message.id)
    }
}
