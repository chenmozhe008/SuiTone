import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LayerPalette: View {
    @Bindable var store: WorkspaceStore
    /// 0 表示智能自动决定层数，3...6 表示手动指定层数。
    @State private var count = 0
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
                        Text(store.layerTask != nil ? "正在本机分层…" : "一键本机分层")
                            .frame(maxWidth: .infinity).frame(height: 36)
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(tint: Color(red: 0.20, green: 0.54, blue: 0.96)))
                    .disabled(store.layerTask != nil || store.generationTask != nil || store.controlsBlocked || store.chatting)
                    if let task = store.layerTask {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(store.status.isEmpty ? "正在本机分离主体并补全背景…" : store.status)
                                .font(.caption).foregroundStyle(Color.white.opacity(0.85)).lineLimit(2)
                            Spacer(minLength: 4)
                            Button("取消") { task.cancel() }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(ToolAccent.blue.text.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(ToolAccent.blue.border.opacity(0.35), lineWidth: 1))
                    } else if let error = store.layerError {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange)
                                .padding(.top, 1)
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.90))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.orange.opacity(0.38), lineWidth: 1))
                    }
                }
                .padding(13)
                .appleGlassCard(cornerRadius: 14)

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
                        Text("分层方式").font(.caption).foregroundStyle(.secondary)
                        Menu {
                            Button("自动（智能分层）") { count = 0 }
                            Divider()
                            ForEach(3...6, id: \.self) { n in
                                Button("指定 \(n) 层") { count = n }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(count == 0 ? "自动（智能）" : "\(count) 层")
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.90))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.55))
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .appleGlassCapsule(interactive: true)
                        }
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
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
                            .disabled(store.layerTask != nil || store.generationTask != nil || store.controlsBlocked || store.chatting)
                    }
                    if !store.aiDraft.isEmpty {
                        Text("当前分层提示：\(store.aiDraft)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let id = store.aiEditMessageID, store.generationTask != nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(store.status.isEmpty ? "正在调用 Nano Banana 3…" : store.status)
                                .font(.caption).foregroundStyle(Color.white.opacity(0.85)).lineLimit(2)
                            Spacer(minLength: 4)
                            Button("取消") { store.cancelGeneration(id) }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(ToolAccent.ai.text.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(ToolAccent.ai.border.opacity(0.45), lineWidth: 1))
                    }
                }
                .padding(13)
                .appleGlassCard(cornerRadius: 14)
            }
            if store.layerRecipe != nil, let task = store.layerTask {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(store.status).font(.caption).lineLimit(2)
                    Spacer()
                    Button("取消") { task.cancel() }.buttonStyle(.plain).font(.caption.weight(.medium))
                }
            }
            if store.layerRecipe != nil, let error = store.layerError {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.orange.opacity(0.38), lineWidth: 1))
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
        VStack(alignment: .leading, spacing: 8) {
            Text(store.layerCanvasEditable ? "在照片上直接拖动选中的图层，下方可缩放或融合光影" : "显示当前合成，退出对比或裁切后可拖动")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.72))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if let layer = store.activeLayer {
                    Button {
                        store.editLayer(layer.id, title: "复位图层位置") { $0.x = 0; $0.y = 0; $0.scale = 1 }
                    } label: {
                        Label("复位位置", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(MatteActionStyle())
                    .help("将当前图层恢复到原始位置和 100% 大小")
                }
                Button {
                    store.exitLayers()
                } label: {
                    Label("退出分层", systemImage: "square.stack.3d.up.slash")
                }
                .buttonStyle(MatteActionStyle())
                .help("结束分层并保留当前画面（可随时撤销），回到未分层状态")
                Spacer(minLength: 0)
            }
            .disabled(store.controlsBlocked || store.generationTask != nil || store.chatting)
        }
        ForEach(recipe.layers.reversed()) { item in
            let on = item.id == store.activeLayer?.id
            HStack(spacing: 7) {
                Button {
                    if !on { store.exitLayerScope() }
                    store.selectedLayerID = item.id
                } label: {
                    HStack(spacing: 8) {
                        LocalPhoto(path: item.path, fill: true)
                            .frame(width: 38, height: 28).background(.black.opacity(0.22))
                            .clipShape(RoundedRectangle(cornerRadius: 4.5))
                        Text(item.name).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).opacity(item.visible ? 1 : 0.5)
                if on && item.visible {
                    Button("仅调此层") { store.setLayerScope(item) }
                        .font(.system(size: 11.5, weight: .medium)).buttonStyle(.plain)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(store.scopedLayer?.id == item.id ? ToolAccent.blue.border.opacity(0.36) : ToolAccent.idleFill, in: RoundedRectangle(cornerRadius: 5.5))
                }
                Button { store.editLayer(item.id, title: item.visible ? "隐藏图层" : "显示图层") { $0.visible.toggle() } } label: {
                    Image(systemName: item.visible ? "eye" : "eye.slash").frame(width: 22, height: 26)
                }.help(item.visible ? "隐藏" : "显示").buttonStyle(.plain)
                    .disabled(item.visible && recipe.layers.filter(\.visible).count == 1)
                Menu {
                    Button("删除图层", role: .destructive) { store.deleteLayer(item.id) }
                        .disabled(recipe.layers.count < 2)
                    Button("另存此层原件为 PNG…") { store.saveLayerPNG(item.path) }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.white.opacity(0.82))
                        .frame(width: 22, height: 26)
                }
                .buttonStyle(.plain).menuIndicator(.hidden)
            }.padding(.horizontal, 10).frame(height: 46)
                .background(on ? Color.white.opacity(0.12) : Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(on ? ToolAccent.blue.border.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 0.75).allowsHitTesting(false))
                .disabled(store.controlsBlocked || store.generationTask != nil || store.chatting)
        }
        HStack(spacing: 8) {
            if let layer = store.activeLayer {
                Text("\(Int(((scale ?? layer.scale)*100).rounded()))%")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .frame(minWidth: 38, alignment: .leading)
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
                Button("改用 Nano Banana 3 智能重拆…") {
                    if store.readyForNB3 { request(0) }
                    else {
                        store.preferredImageServiceInSettings = "gemini"
                        store.settingsTab = "image"
                    }
                }
                if let path = store.current?.operations.last?.generated {
                    Button("另存图层合成为 PNG…") { store.saveLayerPNG(path) }
                }
            } label: {
                Text("融合光影").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(ToolAccent.ai.fill, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }.disabled(store.controlsBlocked || store.generationTask != nil || store.chatting)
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
