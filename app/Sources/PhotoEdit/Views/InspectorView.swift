import SwiftUI

/// 右栏：「对话」「调整」「改图」三主工作区常驻保活（切换不销毁、不丢滚动位置）；
/// 裁切、移除、抠图、画质由画布工具栏进入，点「返回」回到原来的主工作区。
struct InspectorView: View {
    @Bindable var store: WorkspaceStore
    private static let titles = ["repair": "移除杂物", "quality": "画质增强", "cutout": "抠图", "selection": "选区", "crop": "裁切与旋转"]
    private var toolMode: Bool { Self.titles[store.inspectorTab] != nil }
    var body: some View {
        VStack(spacing: 0) {
            if toolMode {
                HStack(spacing: 12) {
                    Button {
                        if store.inspectorTab == "selection", store.selectionForAI { store.finishAISelection() }
                        else { store.inspectorTab = store.lastMainTab }
                    } label: { Label("返回", systemImage: "chevron.backward") }
                    .buttonStyle(.plain).disabled(store.busy || store.repairDraft != nil)
                    Divider().frame(height: 16)
                    Text(Self.titles[store.inspectorTab] ?? "").font(.headline)
                    Spacer()
                    if store.inspectorTab == "crop", store.cropEditing {
                        Text("回车应用").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 14).frame(height: 46)
            } else {
                HStack(spacing: 4) {
                    mainTab("对话", icon: "bubble.left.and.bubble.right.fill", id: "chat")
                    mainTab("调整", icon: "slider.horizontal.3", id: "adjust")
                    mainTab("AI 改图", icon: "sparkles", id: "aiedit", isAI: true)
                }
                .padding(3.5)
                .background(Color(white: 0.095), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.07), lineWidth: 1))
                .padding(.horizontal, 12).padding(.vertical, 9)
                if let layer = store.scopedLayer {
                    HStack {
                        Text("正在单独调整：\(layer.name)").lineLimit(1)
                        Spacer()
                        Button("返回图层") {
                            store.exitLayerScope()
                            store.floatingEditLayers = true
                            store.inspectorTab = "aiedit"
                        }.buttonStyle(.plain).foregroundStyle(Color(red: 0.62, green: 0.86, blue: 1))
                    }.font(.callout).padding(.horizontal, 14).frame(height: 30)
                        .background(ToolAccent.blue.border.opacity(0.14))
                }
            }
            Rectangle().fill(Color.black.opacity(0.68)).frame(height: 1)
            ZStack {
                // 三大主工作区常驻保活：切页不销毁视图树，彻底保留对话滚动位置、调整子分区与改图草稿。
                AssistantPanel(store: store)
                    .opacity(!toolMode && store.inspectorTab == "chat" ? 1 : 0)
                    .allowsHitTesting(!toolMode && store.inspectorTab == "chat")
                Group {
                    if let layer = store.scopedLayer {
                        LayerAdjustPanel(store: store, layer: layer).id((store.current?.assetID ?? "") + layer.id.uuidString)
                    } else {
                        AdjustPanel(store: store)
                    }
                }
                    .opacity(!toolMode && store.inspectorTab == "adjust" ? 1 : 0)
                    .allowsHitTesting(!toolMode && store.inspectorTab == "adjust")
                AIEditWorkspacePanel(store: store)
                    .opacity(!toolMode && store.inspectorTab == "aiedit" ? 1 : 0)
                    .allowsHitTesting(!toolMode && store.inspectorTab == "aiedit")

                if toolMode {
                    Group {
                        switch store.inspectorTab {
                        case "repair": RepairPanel(store: store)
                        case "quality": QualityPanel(store: store)
                        case "cutout": CutoutPanel(store: store)
                        case "selection": SelectionPanel(store: store)
                        case "crop": CropPanel(store: store)
                        default: EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.135))
                }
            }
        }.background(Color(white: 0.135))
            .onChange(of: store.inspectorTab) { old, tab in
                if tab != "adjust" {
                    store.styleTileTask?.cancel()
                    store.styleFillTask?.cancel()
                    store.stopTargetedMix(); store.stopSharpDetail()
                    store.toneControlFocus = nil
                }
                let isMain = ["chat", "adjust", "aiedit"].contains(tab)
                if !isMain {
                    if store.floatingEditOpen { store.closeFloatingEdit() }
                    store.finishRepairTransition(to: tab)
                }
                if old == "adjust" { store.portraitEditingPhotoID = nil }
                if old == "cutout" { store.clearRepairSelection() }
                if tab == "aiedit" {
                    store.grid = false
                    store.exitLayerScope()
                    if !store.floatingEditLayers {
                        store.openAISelection()
                    } else {
                        store.repairEnabled = false
                    }
                    if !store.selectionParts.isEmpty, store.selectionOverlay == nil { store.refreshSelection() }
                } else if isMain {
                    // 切回对话或调整时暂停画布标注，但保留已标好的标记，切回改图可接着用。
                    store.finishAnnotationText()
                    store.repairEnabled = false
                } else {
                    store.repairEnabled = ["repair", "cutout", "selection"].contains(tab)
                }
                if !store.compareAvailable { store.splitCompare = false }
                store.cutoutPreview = nil; store.cutoutSnapshot = nil
                if tab == "cutout" { store.repairTool = "object" }
                store.overlay = ""; store.showOriginal = false; store.localRegion = nil
                if isMain { store.lastMainTab = tab }
                if Self.titles[tab] != nil { store.grid = false }
                if tab == "adjust" { store.loadStyleTiles(); if store.analysis == nil { store.loadAnalysis() } }
                if old == "crop", tab != "crop" {
                    if store.cropEditing { store.commitCrop() }
                    store.cropEditing = false
                    store.cropDraft = nil
                }
                if old == "aiedit", !isMain, !["selection", "repair"].contains(tab) { store.leaveAIEdit() }
            }
    }

    private func mainTab(_ title: String, icon: String, id: String, isAI: Bool = false) -> some View {
        let selected = store.inspectorTab == id
        let tone = isAI ? ToolAccent.ai : ToolAccent.blue
        return Button {
            store.finishEditing()
            store.inspectorTab = id
        } label: {
            HStack(spacing: 5.5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : (isAI ? ToolAccent.ai.text.opacity(0.82) : Color(white: 0.60)))
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 35)
            .foregroundStyle(selected ? Color.white : Color(white: 0.72))
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7.5).fill(tone.fill)
                        .shadow(color: Color.black.opacity(0.28), radius: 3, y: 1)
                } else {
                    RoundedRectangle(cornerRadius: 7.5).fill(Color.clear)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 7.5)
                    .stroke(selected ? tone.border.opacity(0.70) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5))
        }.buttonStyle(.plain)
            .disabled(store.busy || (store.importing && !store.canReviewDuringImport) || store.repairDraft != nil)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Adobe Lightroom / Capture One 风格的精密滑轨：2.5pt 细轨道、语义色光渐变、双向居中 0 刻度、哑光圆钮。
struct ProSliderTrack: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var title: String = ""
    var reset: Double? = nil
    var onEnd: () -> Void
    @State private var hovering = false
    @State private var dragging = false

    private var span: Double { max(1e-6, range.upperBound - range.lowerBound) }
    private var fraction: CGFloat { CGFloat(min(1, max(0, (value - range.lowerBound) / span))) }
    private var isBipolar: Bool { range.lowerBound < 0 && range.upperBound > 0 }
    private var zeroFraction: CGFloat { CGFloat(min(1, max(0, (0 - range.lowerBound) / span))) }

    private var spectrumColors: [Color]? {
        if title.contains("色温") {
            return [Color(red: 0.25, green: 0.54, blue: 0.85), Color(white: 0.28), Color(red: 0.87, green: 0.62, blue: 0.24)]
        }
        if title.contains("色调") {
            return [Color(red: 0.27, green: 0.68, blue: 0.44), Color(white: 0.28), Color(red: 0.82, green: 0.34, blue: 0.64)]
        }
        if title.contains("饱和") || title.contains("色彩密度") {
            return [Color(white: 0.30), Color(red: 0.34, green: 0.64, blue: 0.82)]
        }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let knobSize: CGFloat = (hovering || dragging) ? 11.0 : 9.5
            let trackY = geo.size.height / 2
            let thumbX = min(w - knobSize / 2, max(knobSize / 2, fraction * w))

            ZStack(alignment: .leading) {
                // 底座 2pt 极细轨（Lightroom 精确比例）
                Capsule()
                    .fill(spectrumColors.map { AnyShapeStyle(LinearGradient(colors: $0, startPoint: .leading, endPoint: .trailing)) }
                          ?? AnyShapeStyle(Color.white.opacity(hovering || dragging ? 0.18 : 0.12)))
                    .frame(height: 2)

                // 活动发光填充条（非渐变轨道时绘制）
                if spectrumColors == nil {
                    if isBipolar {
                        let zX = zeroFraction * w
                        let left = min(zX, thumbX)
                        let fillW = abs(thumbX - zX)
                        Capsule()
                            .fill(Color(red: 0.40, green: 0.72, blue: 0.92).opacity(0.92))
                            .frame(width: max(0, fillW), height: 2)
                            .offset(x: left)
                        Rectangle()
                            .fill(Color.white.opacity(0.42))
                            .frame(width: 1, height: 6)
                            .offset(x: zX - 0.5)
                    } else {
                        Capsule()
                            .fill(Color(red: 0.40, green: 0.72, blue: 0.92).opacity(0.92))
                            .frame(width: max(0, thumbX), height: 2)
                    }
                } else if isBipolar {
                    Rectangle()
                        .fill(Color.white.opacity(0.45))
                        .frame(width: 1, height: 6)
                        .offset(x: zeroFraction * w - 0.5)
                }

                // 干净哑光微圆钮
                Circle()
                    .fill(Color(white: dragging ? 1.0 : 0.91))
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: .black.opacity(0.65), radius: dragging ? 2.5 : 1.5, y: 0.5)
                    .position(x: thumbX, y: trackY)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let ratio = min(1, max(0, Double(g.location.x / w)))
                        value = range.lowerBound + ratio * span
                    }
                    .onEnded { _ in
                        dragging = false
                        onEnd()
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    if let reset { value = reset; onEnd() }
                }
            )
        }
        .frame(height: 22)
    }
}

/// 一行精密滑块：名称、专业细轨、等宽数值；双击名称或轨道复位。
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var reset: Double? = nil
    var display: (Double) -> String = { String(format: "%+.0f", $0 * 100) }
    var onEnd: () -> Void
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11.5)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(hovering ? Color.white : Color(white: 0.74))
                .frame(width: 50, alignment: .leading)
                .onTapGesture(count: 2) { if let reset { value = reset; onEnd() } }
                .help(reset == nil ? "" : "双击复位「\(title)」")
            ProSliderTrack(value: $value, range: range, title: title, reset: reset, onEnd: onEnd)
                .accessibilityLabel(title)
            Text(display(value)).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(hovering ? Color.white : Color(white: 0.54))
                .frame(width: 36, alignment: .trailing)
        }
        .onHover { hovering = $0 }
    }
}

/// Photoshop / Lightroom 风格全宽嵌入式 256 级柔和加色直方图：无厚重外框、低饱和三原色光学叠加。
struct ProHistogramCard: View {
    let path: String?
    @Binding var expanded: Bool
    @State private var histogram: ToneHistogram.Smooth256?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("直方图")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Color(white: 0.56))
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(white: 0.46))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).frame(height: 24)
            .background(Color(white: 0.12))

            if expanded {
                ZStack {
                    Color(white: 0.068)
                    Canvas { ctx, size in
                        for i in 1..<4 {
                            let x = size.width * CGFloat(i) / 4
                            var grid = Path()
                            grid.move(to: CGPoint(x: x, y: 0))
                            grid.addLine(to: CGPoint(x: x, y: size.height))
                            ctx.stroke(grid, with: .color(.white.opacity(0.04)), lineWidth: 0.5)
                        }
                        guard let h = histogram else { return }
                        func curvePath(_ bins: [Double]) -> Path {
                            var p = Path()
                            let step = size.width / CGFloat(max(1, bins.count - 1))
                            p.move(to: CGPoint(x: 0, y: size.height))
                            for (i, v) in bins.enumerated() {
                                let y = size.height - CGFloat(v) * (size.height - 5)
                                p.addLine(to: CGPoint(x: CGFloat(i) * step, y: y))
                            }
                            p.addLine(to: CGPoint(x: size.width, y: size.height))
                            p.closeSubpath()
                            return p
                        }
                        var additive = ctx
                        additive.blendMode = .plusLighter
                        let rPath = curvePath(h.red)
                        let gPath = curvePath(h.green)
                        let bPath = curvePath(h.blue)
                        additive.fill(rPath, with: .color(Color(red: 0.58, green: 0.18, blue: 0.18).opacity(0.82)))
                        additive.fill(gPath, with: .color(Color(red: 0.16, green: 0.56, blue: 0.28).opacity(0.82)))
                        additive.fill(bPath, with: .color(Color(red: 0.18, green: 0.36, blue: 0.68).opacity(0.85)))
                        additive.stroke(rPath, with: .color(Color(red: 0.85, green: 0.36, blue: 0.36).opacity(0.45)), lineWidth: 0.6)
                        additive.stroke(gPath, with: .color(Color(red: 0.36, green: 0.80, blue: 0.46).opacity(0.45)), lineWidth: 0.6)
                        additive.stroke(bPath, with: .color(Color(red: 0.40, green: 0.60, blue: 0.90).opacity(0.45)), lineWidth: 0.6)
                    }
                }
                .frame(height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.05), lineWidth: 1))
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            Rectangle().fill(Color.black.opacity(0.68)).frame(height: 1)
        }
        .task(id: path) {
            guard let path else { histogram = nil; return }
            let loaded = await Task.detached(priority: .utility) { ToneHistogram.loadSmooth256(path) }.value
            if !Task.isCancelled { histogram = loaded }
        }
    }
}

struct QualityPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var showTopaz = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("作用于\(store.scopeLabel)").font(.callout).foregroundStyle(.secondary)
            Toggle("降噪", isOn: Binding(get: { store.current?.quality.denoise ?? false }, set: { value in
                store.applyQuality(denoise: value)
            }))
            Picker("分辨率", selection: Binding(get: { store.current?.quality.scale ?? 1 }, set: { value in
                store.applyQuality(scale: value)
            })) {
                Text("原尺寸").tag(1)
                Text("放大 2 倍").tag(2)
                Text("放大 4 倍").tag(4)
            }
            Text("使用本机 AI 模型放大照片。2 倍和 4 倍指宽、高分别放大；小图可优先试 2 倍。")
                .font(.callout).foregroundStyle(.secondary)
            Text("放大可能需要较长时间，也可能改变细节；调整后可预览、对比和撤销。")
                .font(.callout).foregroundStyle(.secondary)
            if store.topazPhotoURL != nil {
                Divider().padding(.vertical, 4)
                DisclosureGroup("外部工具 · Topaz Photo", isExpanded: $showTopaz) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("在 Topaz 中处理并导出后，需手动导入结果。发送时不叠加本机降噪和放大。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if store.topazTask != nil {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("正在准备照片…").font(.callout)
                                Button("取消") { store.topazTask?.cancel() }
                            }
                        } else {
                            Button("在 Topaz Photo 中打开…") { store.openInTopazPhoto() }
                                .buttonStyle(.borderedProminent)
                        }
                        Button("导入 Topaz 处理结果…") { store.chooseImport() }
                            .buttonStyle(.bordered)
                        Text("结果作为新照片导入，原图不变。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.top, 8)
                }
            }
            Spacer()
        }.padding(16).disabled(store.controlsBlocked)
    }
}
