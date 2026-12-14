import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LayerPalette: View {
    @Bindable var store: WorkspaceStore
    @State private var count = 3
    @State private var scale: Double?
    @State private var confirm = false
    @State private var expected: EditSnapshot?
    @State private var identity: String?
    @State private var requestedLayers: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let recipe = store.layerRecipe {
                palette(recipe)
            } else {
                // 卡片 1：本机免费双层拆解（无需 API）
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "cpu")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ToolAccent.blue.text)
                            .frame(width: 28, height: 28)
                            .background(ToolAccent.blue.text.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本机智能分层（免费）").font(.system(size: 13.5, weight: .semibold))
                            Text("前景主体 + 自动补全背景 · 离线不上传").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Button { store.splitLocally() } label: {
                        Text("一键本机分层")
                            .font(.system(size: 12.5, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.generationTask != nil || store.controlsBlocked || store.chatting)
                }
                .padding(12)
                .background(Color(white: 0.175), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))

                // 卡片 2：Gemini Nano Banana 3 云端多层拆解
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.3.layers.3d.top.filled")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ToolAccent.ai.text)
                            .frame(width: 28, height: 28)
                            .background(ToolAccent.ai.text.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Nano Banana 3 多层").font(.system(size: 13.5, weight: .semibold))
                                Text(store.readyForNB3 ? "已就绪" : "未配置 Gemini")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(store.readyForNB3 ? Color.green : Color.orange)
                                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                                    .background((store.readyForNB3 ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                            }
                            Text("支持 3–6 层 RGBA 拆解与重融光影阴影").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        Text("拆分层数").font(.caption).foregroundStyle(.secondary)
                        Picker("图层数量", selection: $count) {
                            ForEach(3...6, id: \.self) { Text("\($0) 层").tag($0) }
                        }.labelsHidden().fixedSize()
                        Spacer(minLength: 0)
                        Button {
                            if store.readyForNB3 {
                                request(count)
                            } else {
                                store.preferredImageServiceInSettings = "gemini"
                                store.settingsTab = "image"
                            }
                        } label: {
                            Text(store.readyForNB3 ? "在线分层…" : "配置 Gemini…")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(store.readyForNB3 ? AnyShapeStyle(ToolAccent.ai.fill) : AnyShapeStyle(Color(white: 0.24)),
                                            in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.12), lineWidth: 1))
                        }.buttonStyle(.plain)
                            .disabled(store.generationTask != nil || store.controlsBlocked || store.chatting)
                    }
                    if !store.aiDraft.isEmpty {
                        Text("当前分层提示：\(store.aiDraft)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .padding(12)
                .background(Color(white: 0.175), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))
            }
            if let task = store.layerTask {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(store.status).font(.caption).lineLimit(2)
                    Spacer()
                    Button("取消") { task.cancel() }.buttonStyle(.plain)
                }
            } else if let id = store.aiEditMessageID, store.generationTask != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(store.status).font(.caption)
                    Spacer()
                    Button("取消") { store.cancelGeneration(id) }.buttonStyle(.plain)
                }
            }
            if let error = store.layerError {
                Text(error).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert(requestedLayers == nil ? "送到 Gemini 融合光影？" : "送到 Gemini 拆分图层？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("继续") {
                guard let expected, let identity else { return }
                store.submitLayerService(count: requestedLayers, expected: expected, expectedID: identity)
            }
        } message: {
            Text("将把当前照片和要求发送到 Nano Banana 3，可能产生费用。结果保存为可撤销的新版本。")
        }
    }

    private func request(_ count: Int?) {
        expected = store.current?.snapshot; identity = store.currentID; requestedLayers = count
        confirm = true
    }
    @ViewBuilder private func palette(_ recipe: LayerRecipe) -> some View {
        HStack {
            Text(store.layerCanvasEditable ? "在照片上拖动选中的图层" : "显示当前合成，退出对比或裁切后可拖动")
                .foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if let layer = store.activeLayer {
                Button("复位") {
                    store.editLayer(layer.id, title: "复位图层位置") { $0.x = 0; $0.y = 0; $0.scale = 1 }
                }.buttonStyle(.plain).foregroundStyle(ToolAccent.blue.text)
            }
        }.font(.caption)
        ForEach(recipe.layers.reversed()) { item in
            let on = item.id == store.activeLayer?.id
            HStack(spacing: 6) {
                Button {
                    if !on { store.exitLayerScope() }
                    store.selectedLayerID = item.id
                } label: {
                    HStack(spacing: 7) {
                        LocalPhoto(path: item.path, fill: true)
                            .frame(width: 33, height: 25).background(.black.opacity(0.22))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text(item.name).font(.callout).lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).opacity(item.visible ? 1 : 0.5)
                if on && item.visible {
                    Button("仅调此层") { store.setLayerScope(item) }
                        .font(.caption).buttonStyle(.plain)
                        .padding(.horizontal, 6).frame(height: 21)
                        .background(store.scopedLayer?.id == item.id ? ToolAccent.blue.border.opacity(0.36) : ToolAccent.idleFill, in: RoundedRectangle(cornerRadius: 5))
                }
                Button { store.editLayer(item.id, title: item.visible ? "隐藏图层" : "显示图层") { $0.visible.toggle() } } label: {
                    Image(systemName: item.visible ? "eye" : "eye.slash").frame(width: 19, height: 24)
                }.help(item.visible ? "隐藏" : "显示").buttonStyle(.plain)
                    .disabled(item.visible && recipe.layers.filter(\.visible).count == 1)
                Menu {
                    Button("删除图层", role: .destructive) { store.deleteLayer(item.id) }
                        .disabled(recipe.layers.count < 2)
                    Button("另存此层原件为 PNG…") { store.saveLayerPNG(item.path) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 21)
            }.padding(.horizontal, 7).frame(height: 37)
                .background(on ? ToolAccent.blue.border.opacity(0.12) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? ToolAccent.blue.border.opacity(0.6) : ToolAccent.idleBorder).allowsHitTesting(false))
                .disabled(store.controlsBlocked || store.generationTask != nil || store.chatting)
        }
        HStack {
            if let layer = store.activeLayer {
                Text("\(Int(((scale ?? layer.scale)*100).rounded()))%").monospacedDigit().frame(minWidth: 35)
                ProSliderTrack(value: Binding(get: { scale ?? layer.scale }, set: { scale = $0 }), range: 0.25...2, title: "缩放图层", reset: 1.0) {
                    if let value = scale {
                        store.editLayer(layer.id, title: "缩放图层") { $0.scale = value; $0.move(dx: 0, dy: 0) }
                        scale = nil
                    }
                }.accessibilityLabel("缩放图层").frame(minWidth: 55)
                    .onChange(of: layer.id) { _, _ in scale = nil }
            }
            Menu {
                Button(recipe.shadow ? "移除本机投影" : "本机投影预览") { store.flipLocalShadow() }
                    .disabled(recipe.layers.filter(\.visible).count < 2)
                Button("Nano Banana 3 融合光影…") {
                    if store.readyForNB3 { request(nil) }
                    else {
                        store.preferredImageServiceInSettings = "gemini"
                        store.settingsTab = "image"
                    }
                }
                Divider()
                if let path = store.current?.operations.last?.generated {
                    Button("另存图层合成为 PNG…") { store.saveLayerPNG(path) }
                }
            } label: {
                Text("融合光影").font(.callout.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 27)
                    .background(ToolAccent.ai.fill, in: RoundedRectangle(cornerRadius: 7))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.font(.caption).disabled(store.controlsBlocked || store.generationTask != nil || store.chatting)
    }

}

extension WorkspaceStore {
    func saveLayerPNG(_ path: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "图层.png"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            let source = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SuiTone/generated").resolvingSymlinksInPath().standardizedFileURL.path + "/"
            guard source.path.hasPrefix(root), source.pathExtension.lowercased() == "png" else { throw EngineError(message: "没有可用的图层文件。") }
            // 不覆盖原件；另存透明结果不经过整图调色、压缩或滤镜。
            try FileManager.default.copyItem(at: source, to: target)
            status = "已另存 PNG"
        } catch { self.error = error.localizedDescription }
    }
}

struct LayerAdjustPanel: View {
    @Bindable var store: WorkspaceStore
    let layer: EditableLayer
    @State private var draft: LayerTone?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("光线与颜色").font(.headline)
                Spacer()
                Button("复位") { draft = nil; store.editLayer(layer.id, title: "重置单层调色") { $0.params = LayerTone() } }
            }
            slider("曝光", \.exposure, -2...2)
            slider("对比", \.contrast, -1...1)
            slider("色温", \.temperature, -1...1)
            slider("饱和度", \.saturation, 0...2)
            Spacer()
        }.padding(16).disabled(store.controlsBlocked || store.generationTask != nil)
    }

    private func slider(_ label: String, _ key: WritableKeyPath<LayerTone, Double>, _ range: ClosedRange<Double>) -> some View {
        ValueSlider(title: label, value: Binding(get: { (draft ?? layer.params)[keyPath: key] }, set: { v in
            var next = draft ?? layer.params; next[keyPath: key] = v; draft = next
        }), range: range, reset: LayerTone()[keyPath: key], display: { String(format: "%.2f", $0) }) {
            guard let next = draft else { return }
            store.applyLayerTone(next, to: layer.id)
            draft = nil
        }
    }
}

struct LayerDragSurface: View {
    @Bindable var store: WorkspaceStore
    let recipe: LayerRecipe
    let layer: EditableLayer
    @GestureState private var delta = CGSize.zero

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let moved = moving(layer, by: delta, in: size)
            let rect = moved.rect
            ZStack(alignment: .topLeading) {
                if delta != .zero {
                    // 拖动时只做几何预览，松手后用真实图层管线重算一次。
                    Color(white: 0.5)
                    ForEach(recipe.layers) { item in
                        if item.visible { render(item.id == layer.id ? moved : item, size: size) }
                    }
                }
                RoundedRectangle(cornerRadius: 2).strokeBorder(ToolAccent.blue.border, lineWidth: 1.25)
                    .overlay(alignment: .topLeading) { Circle().fill(.white).frame(width: 6, height: 6) }
                    .frame(width: max(1,rect.width * size.width), height: max(1,rect.height * size.height))
                    .contentShape(Rectangle())
                    .position(x: rect.midX * size.width, y: rect.midY * size.height)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("layer-canvas"))
                        .updating($delta) { event, value, _ in value = event.translation }
                        .onEnded { event in
                            let placement = moving(layer, by: event.translation, in: size)
                            store.editLayer(layer.id, title: "移动图层") { $0.x = placement.x; $0.y = placement.y }
                        })
                    .accessibilityLabel("拖动\(layer.name)")
            }.frame(width: size.width, height: size.height).clipped().coordinateSpace(name: "layer-canvas")
        }.allowsHitTesting(!store.controlsBlocked && store.generationTask == nil && !store.chatting)
    }

    private func moving(_ item: EditableLayer, by delta: CGSize, in size: CGSize) -> EditableLayer {
        var copy = item
        copy.move(dx: delta.width / max(size.width,1), dy: delta.height / max(size.height,1))
        return copy
    }

    private func render(_ item: EditableLayer, size: CGSize) -> some View {
        let area = item.bounds
        let anchor = UnitPoint(x: (area[0]+area[2])/2, y: (area[1]+area[3])/2)
        return LocalPhoto(path: item.path).frame(width: size.width, height: size.height)
            .scaleEffect(item.scale, anchor: anchor)
            .offset(x: item.x * size.width, y: item.y * size.height).allowsHitTesting(false)
    }
}
