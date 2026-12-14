import SwiftUI

/// 精调色彩工具：八色混色（带色点与图上拖色）+ 达芬奇风格精密暗黑三色轮（整行可点展开 + 双击归零）。
struct ColorAdjustmentTools: View {
    @Bindable var store: WorkspaceStore
    @Binding var mixExpanded: Bool
    @Binding var wheelsExpanded: Bool
    @State private var mixChannel: HSLMixChannel = .saturation
    @State private var tonalRange: TonalRange = .midtones

    private let bands: [(key: String, title: String, hue: Double)] = [
        ("red", "红色", 0), ("orange", "橙色", 32), ("yellow", "黄色", 56), ("green", "绿色", 125),
        ("aqua", "青绿", 174), ("blue", "蓝色", 216), ("purple", "紫色", 272), ("magenta", "洋红", 322)
    ]

    private var parameters: AdjustmentParameters { store.current?.parameters ?? .init() }
    private var hslEdited: Bool { parameters.hsl.values.contains { $0.values.contains { abs($0) > 0.005 } } }
    private var wheelsEdited: Bool {
        TonalRange.allCases.contains { parameters[keyPath: $0.chroma] > 0.05 } || abs(parameters.colorBalance) > 0.005
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1. 八色混色（整行可点折叠头 + 独立复位）
            collapsibleHeader("八色混色", expanded: $mixExpanded, edited: hslEdited, onReset: {
                store.change("重置八色混色") { $0.hsl.removeAll() }
            })
            .id(ToneControlDestination.hsl)

            if mixExpanded {
                mixingControls
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }

            Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)

            // 2. 三色轮（整行可点折叠头 + 独立复位）
            collapsibleHeader("三色轮", expanded: $wheelsExpanded, edited: wheelsEdited, onReset: {
                store.change("重置色轮") { params in
                    for range in TonalRange.allCases {
                        params[keyPath: range.hue] = range.defaultHue
                        params[keyPath: range.chroma] = 0
                    }
                    params.colorBalance = 0
                }
            })
            .id(ToneControlDestination.wheels)

            if wheelsExpanded {
                wheelControls
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }
        }
    }

    private func collapsibleHeader(_ title: String, expanded: Binding<Bool>, edited: Bool,
                                   onReset: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { expanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(white: 0.56))
                        .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                        .frame(width: 12)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.90))
                    if edited {
                        Circle().fill(ToolAccent.blue.border).frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(edited ? "已调整" : "")

            if edited {
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(white: 0.68))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("重置" + title)
            }
        }
    }

    private var mixingControls: some View {
        VStack(spacing: 9) {
            SegmentedChoice(options: HSLMixChannel.allCases.map {
                .init(value: $0, title: $0.title)
            }, selection: $mixChannel, height: 30)

            HStack {
                Text("可直接在照片上拖动采样调色")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(white: 0.48))
                Spacer()
                let active = store.targetedMixChannel != nil
                Button {
                    if active { store.stopTargetedMix() }
                    else { store.startTargetedMix(mixChannel) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "scope").font(.system(size: 11, weight: .semibold))
                        Text(active ? "结束图上拖色" : "在照片上拖").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(active ? 1 : 0.88))
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.22)),
                                in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? ToolAccent.blue.border.opacity(0.8) : Color.white.opacity(0.10), lineWidth: 1))
                }.buttonStyle(.plain)
            }
            .onChange(of: mixChannel) { _, new in
                if store.targetedMixChannel != nil { store.startTargetedMix(new) }
            }
            .onDisappear { store.stopTargetedMix() }

            ForEach(bands, id: \.key) { band in
                let channel = mixChannel
                let label = band.title + channel.title
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(hue: band.hue / 360, saturation: 0.72, brightness: 0.88))
                        .frame(width: 8, height: 8)
                    ValueSlider(title: band.title, value: Binding(get: {
                        parameters.hsl[band.key]?[channel.rawValue] ?? 0
                    }, set: { value in
                        store.beginEditing(label)
                        store.update { params in
                            params.setMix(value, band: band.key, channel: channel)
                        }
                    }), range: -1...1, reset: 0, onEnd: store.finishEditing)
                }
            }
        }
    }

    private var wheelControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                ForEach(TonalRange.allCases) { range in
                    let isSelected = tonalRange == range
                    let chromaVal = parameters[keyPath: range.chroma]
                    VStack(spacing: 6) {
                        DaVinciColorWheel(
                            hue: parameters[keyPath: range.hue],
                            chroma: chromaVal,
                            selected: isSelected,
                            onSelect: { tonalRange = range },
                            onChange: { hue, chroma in
                                tonalRange = range
                                store.beginEditing(range.title + "色轮")
                                store.update {
                                    $0[keyPath: range.hue] = hue
                                    $0[keyPath: range.chroma] = chroma
                                }
                            },
                            onReset: {
                                store.change("重置" + range.title + "色轮") {
                                    $0[keyPath: range.hue] = range.defaultHue
                                    $0[keyPath: range.chroma] = 0
                                }
                            },
                            onEnd: store.finishEditing
                        )
                        .accessibilityHidden(true)

                        HStack(spacing: 3) {
                            Text(range.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : Color(white: 0.66))
                            if chromaVal > 0.2 {
                                Text("\(Int((chromaVal / 30 * 100).rounded()))%")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(ToolAccent.blue.text)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { tonalRange = range }
                }
            }
            .padding(.horizontal, 2)

            SegmentedChoice(options: TonalRange.allCases.map {
                .init(value: $0, title: $0.title)
            }, selection: $tonalRange, height: 30)

            VStack(spacing: 8) {
                wheelSlider("色相", tonalRange.hue, -180...180, reset: tonalRange.defaultHue) { String(format: "%+.0f°", $0) }
                wheelSlider("强度", tonalRange.chroma, 0...30, reset: 0) { String(format: "%.0f%%", $0 / 30 * 100) }
                wheelSlider("平衡", \.colorBalance, -1...1, reset: 0) { String(format: "%+.0f", $0 * 100) }
            }

            HStack {
                Text("双击任意色轮可单独归零")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(white: 0.46))
                Spacer()
                Button {
                    store.change("重置色轮") { params in
                        for range in TonalRange.allCases {
                            params[keyPath: range.hue] = range.defaultHue
                            params[keyPath: range.chroma] = 0
                        }
                        params.colorBalance = 0
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 10.5, weight: .medium))
                        Text("重置色轮").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(wheelsEdited ? Color.white.opacity(0.88) : Color(white: 0.42))
                    .padding(.horizontal, 9).frame(height: 26)
                    .background(wheelsEdited ? Color(white: 0.22) : Color(white: 0.15), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(wheelsEdited ? 0.10 : 0.04), lineWidth: 1))
                }.buttonStyle(.plain).disabled(!wheelsEdited)
            }
        }
    }

    private func wheelSlider(_ title: String, _ key: WritableKeyPath<AdjustmentParameters, Double>,
                             _ range: ClosedRange<Double>, reset: Double, display: @escaping (Double) -> String) -> some View {
        ValueSlider(title: title, value: Binding(get: {
            parameters[keyPath: key]
        }, set: { value in
            store.beginEditing(title == "平衡" ? "色轮平衡" : tonalRange.title + title)
            store.update { $0[keyPath: key] = value }
        }), range: range, reset: reset, display: display, onEnd: store.finishEditing)
    }

    private enum TonalRange: CaseIterable, Identifiable {
        case shadows, midtones, highlights
        var id: Self { self }
        var title: String {
            switch self {
            case .shadows: "阴影"
            case .midtones: "中间调"
            case .highlights: "高光"
            }
        }
        var hue: WritableKeyPath<AdjustmentParameters, Double> {
            switch self {
            case .shadows: \.shadowHue
            case .midtones: \.midtoneHue
            case .highlights: \.highlightHue
            }
        }
        var chroma: WritableKeyPath<AdjustmentParameters, Double> {
            switch self {
            case .shadows: \.shadowChroma
            case .midtones: \.midtoneChroma
            case .highlights: \.highlightChroma
            }
        }
        var defaultHue: Double { AdjustmentParameters()[keyPath: hue] }
    }
}

/// 达芬奇（DaVinci Resolve）风格暗黑精密色轮：
/// 外圈精细光谱环 + 内部深炭黑同心刻度圆与十字准星 + 微光方向向量 + 中空精准光标 + 双击归零。
private struct DaVinciColorWheel: View {
    var hue: Double
    var chroma: Double
    var selected: Bool
    var onSelect: () -> Void
    var onChange: (Double, Double) -> Void
    var onReset: () -> Void
    var onEnd: () -> Void

    // 与引擎 Lab 色相方向严格一致
    private static let ringColors: [Color] = [
        0xec6b93, 0xeb7469, 0xdd8d4b, 0xc3a344, 0x8db24d, 0x4bb56e, 0x00b89e,
        0x00b4cc, 0x1aa8ee, 0x529bf5, 0x9b8bed, 0xd47ac9, 0xec6b93
    ].map { (rgb: Int) in
        Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    private var activeTint: Color {
        let normalized = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return Color(hue: normalized / 360.0, saturation: 0.72, brightness: 0.92)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let outerR = size / 2
            let ringWidth: CGFloat = 2.6
            let innerR = max(1, outerR - ringWidth - 2)
            let travel = max(1, innerR - 5)
            let radians = hue * .pi / 180
            let dist = travel * min(1, max(0, chroma / 30))
            let handle = CGPoint(x: center.x + dist * cos(radians), y: center.y + dist * sin(radians))

            Canvas { context, _ in
                let outerRect = CGRect(x: center.x - outerR + ringWidth / 2, y: center.y - outerR + ringWidth / 2,
                                       width: (outerR - ringWidth / 2) * 2, height: (outerR - ringWidth / 2) * 2)
                // 1. 深炭黑哑光盘面
                let diskRect = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
                context.fill(Path(ellipseIn: diskRect), with: .color(Color(white: 0.105)))

                // 2. 当有色彩偏移时，盘面泛出极其克制的微光色晕
                if chroma > 0.2 {
                    context.fill(
                        Path(ellipseIn: diskRect),
                        with: .radialGradient(
                            Gradient(colors: [activeTint.opacity(min(0.24, chroma / 30 * 0.28)), .clear]),
                            center: handle,
                            startRadius: 2,
                            endRadius: innerR * 1.15
                        )
                    )
                }

                // 3. 同心刻度环（35% / 70%）+ 精密十字准星
                for frac in [0.35, 0.70] {
                    let r = innerR * frac
                    let cRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    context.stroke(Path(ellipseIn: cRect), with: .color(.white.opacity(0.08)), lineWidth: 0.7)
                }
                var cross = Path()
                cross.move(to: CGPoint(x: center.x - innerR + 2, y: center.y))
                cross.addLine(to: CGPoint(x: center.x + innerR - 2, y: center.y))
                cross.move(to: CGPoint(x: center.x, y: center.y - innerR + 2))
                cross.addLine(to: CGPoint(x: center.x, y: center.y + innerR - 2))
                context.stroke(cross, with: .color(.white.opacity(0.10)), lineWidth: 0.7)

                // 4. 外圈精密光谱环（选中时更锐利明亮）
                context.stroke(
                    Path(ellipseIn: outerRect),
                    with: .conicGradient(Gradient(colors: Self.ringColors), center: center),
                    lineWidth: selected ? ringWidth + 0.6 : ringWidth
                )
                if selected {
                    context.stroke(Path(ellipseIn: diskRect), with: .color(.white.opacity(0.24)), lineWidth: 0.8)
                }

                // 5. 中心到光标的向量指示线
                if dist > 2 {
                    var vec = Path()
                    vec.move(to: center)
                    vec.addLine(to: handle)
                    context.stroke(vec, with: .color(activeTint.opacity(0.82)), lineWidth: 1.4)
                }

                // 6. 中心原点微点
                let dot = Path(ellipseIn: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3, height: 3))
                context.fill(dot, with: .color(.white.opacity(0.35)))

                // 7. 精细中空光标柄
                let hR: CGFloat = 5.0
                let hRect = CGRect(x: handle.x - hR, y: handle.y - hR, width: hR * 2, height: hR * 2)
                context.fill(Path(ellipseIn: hRect), with: .color(Color(white: 0.08).opacity(0.85)))
                context.stroke(Path(ellipseIn: hRect), with: .color(Color.white), lineWidth: 1.6)
            }
            .background(InspectorCrosshair(circular: true).allowsHitTesting(false))
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                onSelect()
                let x = value.location.x - center.x, y = value.location.y - center.y
                let distance = hypot(x, y)
                let newHue = distance < 2 ? hue : atan2(y, x) * 180 / .pi
                onChange(newHue, distance < 2 ? 0 : min(distance / travel, 1) * 30)
            }.onEnded { _ in onEnd() })
            .simultaneousGesture(TapGesture(count: 2).onEnded { onReset() })
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
