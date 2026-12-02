import SwiftUI

struct ToneCurveControl: View {
    @Bindable var store: WorkspaceStore
    @State private var expanded = false
    @State private var channel: Channel = .luma
    @State private var selected: Int?
    @State private var dragging: Int?
    @State private var histogram: ToneHistogram?
    @State private var histogramPhotoID: String?

    private static let diagonal = [[0.0, 0.0], [1.0, 1.0]]
    private var points: [[Double]] { store.current?.parameters.curves[channel.rawValue] ?? Self.diagonal }
    private var histogramPath: String? {
        guard expanded, let photo = store.current, photo.ready, !photo.isMissing else { return nil }
        return photo.previewPath ?? photo.imported.original
    }
    private var bins: [Int]? {
        guard let histogram, histogramPhotoID == store.currentID else { return nil }
        switch channel {
        case .luma: return histogram.luma
        case .red: return histogram.red
        case .green: return histogram.green
        case .blue: return histogram.blue
        }
    }

    var body: some View {
        DisclosureGroup("曲线", isExpanded: $expanded) {
            VStack(spacing: 10) {
                Picker("曲线通道", selection: $channel) {
                    ForEach(Channel.allCases) { channel in Text(channel.title).tag(channel) }
                }.pickerStyle(.segmented).labelsHidden()
                graph.aspectRatio(1.2, contentMode: .fit)
                HStack {
                    if bins != nil { Text("预览直方图") }
                    Spacer()
                    if let selected, points.indices.contains(selected) {
                        let node = points[selected]
                        Text("输入 \(Int((node[0] * 100).rounded())) · 输出 \(Int((node[1] * 100).rounded()))")
                            .monospacedDigit()
                    }
                }.font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("删除点", action: deletePoint)
                        .disabled(selected.map { $0 <= 0 || $0 >= points.count - 1 } ?? true)
                    Spacer()
                    Button("重置通道") {
                        store.change("重置" + channel.title + "曲线") { $0.curves[channel.rawValue] = nil }
                        selected = nil
                    }.disabled(store.current?.parameters.curves[channel.rawValue] == nil)
                }.controlSize(.small)
            }.padding(.top, 10)
        }
        .task(id: histogramPath) {
            guard let path = histogramPath else { histogram = nil; return }
            let photoID = store.currentID
            let result = await Task.detached(priority: .utility) { ToneHistogram.load(path) }.value
            guard !Task.isCancelled, histogramPath == path, store.currentID == photoID else { return }
            histogram = result
            histogramPhotoID = photoID
        }
        .onChange(of: channel) { _, _ in selected = nil; dragging = nil }
        .onChange(of: store.currentID) { _, _ in selected = nil; dragging = nil }
    }

    private var graph: some View {
        let distribution = bins
        return GeometryReader { geometry in
            let rect = CGRect(origin: .zero, size: geometry.size).insetBy(dx: 8, dy: 8)
            Canvas { context, _ in
                if let distribution, let peak = distribution.max(), peak > 0 {
                    let barWidth = rect.width / CGFloat(distribution.count)
                    var bars = Path()
                    for (index, count) in distribution.enumerated() where count > 0 {
                        let height = rect.height * sqrt(Double(count) / Double(peak))
                        bars.addRect(CGRect(x: rect.minX + CGFloat(index) * barWidth,
                                           y: rect.maxY - height, width: barWidth, height: height))
                    }
                    context.fill(bars, with: .color(channel.color.opacity(0.22)))
                }
                for index in 1...3 {
                    let frac = Double(index) / 4
                    let x = rect.minX + rect.width * frac
                    let y = rect.minY + rect.height * frac
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: rect.minY)); line.addLine(to: CGPoint(x: x, y: rect.maxY))
                    line.move(to: CGPoint(x: rect.minX, y: y)); line.addLine(to: CGPoint(x: rect.maxX, y: y))
                    context.stroke(line, with: .color(.secondary.opacity(0.3)))
                }
                var reference = Path()
                reference.move(to: location(Self.diagonal[0], in: rect))
                reference.addLine(to: location(Self.diagonal[1], in: rect))
                context.stroke(reference, with: .color(.secondary.opacity(0.55)), style: StrokeStyle(dash: [3, 3]))
                var curve = Path()
                curve.addLines(points.map { location($0, in: rect) })
                context.stroke(curve, with: .color(channel.color), lineWidth: 2)
                for (index, node) in points.enumerated() {
                    let point = location(node, in: rect)
                    let radius: CGFloat = index == selected ? 5 : 3.5
                    let shape = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                      width: 2 * radius, height: 2 * radius))
                    context.fill(shape, with: .color(index == selected ? .accentColor : channel.color))
                }
            }
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                drag(from: value.startLocation, to: value.location, in: rect)
            }.onEnded { _ in
                dragging = nil
                store.finishEditing()
            })
            .accessibilityLabel(channel.title + "曲线")
            .help("背景显示该通道在当前预览中的分布。点击添加节点，拖动调整。")
        }
    }

    private func location(_ point: [Double], in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + point[0] * rect.width, y: rect.maxY - point[1] * rect.height)
    }

    private func drag(from start: CGPoint, to end: CGPoint, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let x = min(1, max(0, (end.x - rect.minX) / rect.width))
        let y = min(1, max(0, (rect.maxY - end.y) / rect.height))
        var updated = points
        if dragging == nil {
            if let nearby = points.indices.min(by: { distance(points[$0], to: start, in: rect) < distance(points[$1], to: start, in: rect) }),
               distance(points[nearby], to: start, in: rect) <= 11 {
                dragging = nearby
            } else if let next = points.firstIndex(where: { $0[0] > x }), next > 0, points.count < 12,
                      x > points[next - 1][0] + 0.004, x < points[next][0] - 0.004 {
                updated.insert([x, y], at: next)
                dragging = next
            }
        }
        guard let index = dragging, updated.indices.contains(index) else { return }
        let input: Double
        if index == 0 { input = 0 }
        else if index == updated.count - 1 { input = 1 }
        else { input = min(updated[index + 1][0] - 0.004, max(updated[index - 1][0] + 0.004, x)) }
        updated[index] = [input, y]
        selected = index
        store.beginEditing(channel.title + "曲线")
        store.update { $0.curves[channel.rawValue] = updated == Self.diagonal ? nil : updated }
    }

    private func distance(_ point: [Double], to target: CGPoint, in rect: CGRect) -> Double {
        let node = location(point, in: rect)
        return hypot(node.x - target.x, node.y - target.y)
    }

    private func deletePoint() {
        guard let selected, selected > 0, selected < points.count - 1 else { return }
        var updated = points
        updated.remove(at: selected)
        store.change("删除" + channel.title + "曲线节点") {
            $0.curves[channel.rawValue] = updated == Self.diagonal ? nil : updated
        }
        self.selected = nil
    }

    private enum Channel: String, CaseIterable, Identifiable {
        case luma, red, green, blue
        var id: Self { self }
        var title: String {
            switch self {
            case .luma: "明暗"
            case .red: "红"
            case .green: "绿"
            case .blue: "蓝"
            }
        }
        var color: Color {
            switch self {
            case .luma: .primary
            case .red: .red
            case .green: .green
            case .blue: .blue
            }
        }
    }
}
