import SwiftUI

struct ColorAdjustmentTools: View {
    @Bindable var store: WorkspaceStore
    @Binding var mixExpanded: Bool
    @Binding var wheelsExpanded: Bool
    @State private var mixChannel: HSLMixChannel = .saturation
    @State private var tonalRange: TonalRange = .midtones

    private let bands: [(key: String, title: String, hue: Double)] = [
        ("red", "红色", 0), ("orange", "橙色", 35), ("yellow", "黄色", 62), ("green", "绿色", 120),
        ("aqua", "青绿", 170), ("blue", "蓝色", 220), ("purple", "紫色", 275), ("magenta", "洋红", 320)
    ]

    private var parameters: AdjustmentParameters { store.current?.parameters ?? .init() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            DisclosureGroup(isExpanded: $mixExpanded) {
                mixingControls.padding(.top, 10)
            } label: {
                toolLabel("八色混色", edited: parameters.hsl.values.contains { $0.values.contains { $0 != 0 } })
            }.id(ToneControlDestination.hsl)
            Divider()
            DisclosureGroup(isExpanded: $wheelsExpanded) {
                wheelControls.padding(.top, 10)
            } label: {
                toolLabel("色轮", edited: TonalRange.allCases.contains { parameters[keyPath: $0.chroma] > 0 }
                    || parameters.colorBalance != 0)
            }.id(ToneControlDestination.wheels)
        }
    }

    private func toolLabel(_ title: String, edited: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout.weight(.medium))
            if edited { Circle().fill(.blue).frame(width: 5, height: 5).accessibilityHidden(true) }
        }
        .accessibilityValue(edited ? "已调整" : "")
    }

    private var mixingControls: some View {
        VStack(spacing: 8) {
            Picker("混色项目", selection: $mixChannel) {
                ForEach(HSLMixChannel.allCases) { channel in
                    Text(channel.title).tag(channel)
                }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Spacer()
                Button(store.targetedMixChannel == nil ? "在照片上拖" : "结束图上拖色", systemImage: "scope") {
                    if store.targetedMixChannel == nil { store.startTargetedMix(mixChannel) }
                    else { store.stopTargetedMix() }
                }.controlSize(.small)
            }
            .onChange(of: mixChannel) { _, new in
                if store.targetedMixChannel != nil { store.startTargetedMix(new) }
            }
            .onDisappear { store.stopTargetedMix() }
            ForEach(bands, id: \.key) { band in
                let channel = mixChannel
                let label = band.title + channel.title
                ValueSlider(title: band.title, value: Binding(get: {
                    parameters.hsl[band.key]?[channel.rawValue] ?? 0
                }, set: { value in
                    store.beginEditing(label)
                    store.update { params in
                        params.setMix(value, band: band.key, channel: channel)
                    }
                }), range: -1...1, reset: 0, onEnd: store.finishEditing)
                .tint(Color(hue: band.hue / 360, saturation: 0.68, brightness: 0.9))
            }
        }
    }

    private var wheelControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(TonalRange.allCases) { range in
                    VStack(spacing: 5) {
                        TonalColorWheel(hue: parameters[keyPath: range.hue], chroma: parameters[keyPath: range.chroma],
                                        selected: tonalRange == range, onChange: { hue, chroma in
                            tonalRange = range
                            store.beginEditing(range.title + "色轮")
                            store.update {
                                $0[keyPath: range.hue] = hue
                                $0[keyPath: range.chroma] = chroma
                            }
                        }, onEnd: store.finishEditing)
                        .accessibilityHidden(true)
                        Text(range.title).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }
            Picker("色轮范围", selection: $tonalRange) {
                ForEach(TonalRange.allCases) { range in Text(range.title).tag(range) }
            }.pickerStyle(.segmented).labelsHidden()
            wheelSlider("色相", tonalRange.hue, -180...180, reset: tonalRange.defaultHue) { String(format: "%+.0f°", $0) }
            wheelSlider("强度", tonalRange.chroma, 0...30, reset: 0) { String(format: "%.0f%%", $0 / 30 * 100) }
            wheelSlider("平衡", \.colorBalance, -1...1, reset: 0) { String(format: "%+.0f", $0 * 100) }
            HStack {
                Spacer()
                Button("重置色轮") {
                    store.change("重置色轮") { params in
                        for range in TonalRange.allCases {
                            params[keyPath: range.hue] = range.defaultHue
                            params[keyPath: range.chroma] = 0
                        }
                        params.colorBalance = 0
                    }
                }.controlSize(.small)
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

private struct TonalColorWheel: View {
    var hue: Double
    var chroma: Double
    var selected: Bool
    var onChange: (Double, Double) -> Void
    var onEnd: () -> Void

    // 与引擎方向一致。沿 Lab 色相角每 30° 取一组 sRGB 显示色。
    private static let colors: [Color] = [
        0xec799f, 0xec7e75, 0xd98c54, 0xb79b45, 0x8ba850, 0x54b071, 0x00b39c,
        0x00b3c7, 0x00ade7, 0x4ea2f3, 0xa092e8, 0xd382c9, 0xec799f
    ].map { (rgb: Int) in
        Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let faceRadius = min(center.x, center.y)
            let travel = max(1, faceRadius - 6)
            let radians = hue * .pi / 180
            let radius = travel * chroma / 30
            ZStack {
                Circle().fill(AngularGradient(colors: Self.colors, center: .center))
                Circle().fill(RadialGradient(colors: [Color(white: 0.56), .clear], center: .center,
                                             startRadius: 0, endRadius: faceRadius))
                Circle().strokeBorder(.white.opacity(selected ? 0.65 : 0.16), lineWidth: 1)
                Circle().fill(.black.opacity(0.28)).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                    .frame(width: 11, height: 11)
                    .position(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
                    .allowsHitTesting(false)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let x = value.location.x - center.x, y = value.location.y - center.y
                let distance = hypot(x, y)
                let newHue = distance < 1 ? hue : atan2(y, x) * 180 / .pi
                onChange(newHue, distance < 1 ? 0 : min(distance / travel, 1) * 30)
            }.onEnded { _ in onEnd() })
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
