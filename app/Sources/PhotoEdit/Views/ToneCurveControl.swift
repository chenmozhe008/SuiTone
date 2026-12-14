import SwiftUI

/// PS / Lightroom 级色调曲线：256 级丝滑面积直方图 + 单调三次样条平滑曲线 + 整行可点折叠头 + 双击/拖出删除节点。
struct ToneCurveControl: View {
    @Bindable var store: WorkspaceStore
    @Binding var expanded: Bool
    @State private var channel: Channel = .luma
    @State private var selected: Int?
    @State private var dragging: Int?
    @State private var dragOutside = false
    @State private var histogram: ToneHistogram.Smooth256?
    @State private var histogramPhotoID: String?

    private static let diagonal = [[0.0, 0.0], [1.0, 1.0]]
    private var points: [[Double]] { store.current?.parameters.curves[channel.rawValue] ?? Self.diagonal }
    private var anyEdited: Bool { !(store.current?.parameters.curves.isEmpty ?? true) }
    private var channelEdited: Bool { store.current?.parameters.curves[channel.rawValue] != nil }

    private var histogramPath: String? {
        guard expanded, let photo = store.current, photo.ready, !photo.isMissing else { return nil }
        return photo.previewPath ?? photo.imported.original
    }

    private var smoothBins: [Double]? {
        guard let histogram, histogramPhotoID == store.currentID else { return nil }
        switch channel {
        case .luma: return histogram.luma
        case .red: return histogram.red
        case .green: return histogram.green
        case .blue: return histogram.blue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 整行可点折叠标题栏（替代只能点 8px 小三角的 DisclosureGroup）
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(white: 0.56))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .frame(width: 12)
                        Text("色调曲线")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.90))
                        if anyEdited {
                            Circle().fill(ToolAccent.blue.border).frame(width: 5, height: 5)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)

                if anyEdited {
                    Button {
                        store.change("重置全部曲线") { $0.curves.removeAll() }
                        selected = nil
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(white: 0.68))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help("重置全部通道曲线")
                }
            }

            if expanded {
                VStack(spacing: 10) {
                    SegmentedChoice(options: Channel.allCases.map {
                        .init(value: $0, title: $0.title)
                    }, selection: $channel, height: 30)

                    graph.aspectRatio(1.18, contentMode: .fit)

                    HStack(spacing: 8) {
                        secondaryButton("删除点", icon: "minus.circle",
                                        disabled: selected.map { $0 <= 0 || $0 >= points.count - 1 } ?? true,
                                        action: deletePoint)
                        Spacer()
                        if let selected, points.indices.contains(selected) {
                            let node = points[selected]
                            Text("\(Int((node[0] * 100).rounded())) → \(Int((node[1] * 100).rounded()))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color(white: 0.68))
                        } else {
                            Text("点曲线加点 · 拖出框外删点")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color(white: 0.46))
                        }
                        Spacer()
                        secondaryButton("重置通道", icon: "arrow.counterclockwise",
                                        disabled: !channelEdited) {
                            store.change("重置" + channel.title + "曲线") { $0.curves[channel.rawValue] = nil }
                            selected = nil
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
        }
        .task(id: histogramPath) {
            guard let path = histogramPath else { histogram = nil; return }
            let photoID = store.currentID
            let result = await Task.detached(priority: .utility) { ToneHistogram.loadSmooth256(path) }.value
            guard !Task.isCancelled, histogramPath == path, store.currentID == photoID else { return }
            histogram = result
            histogramPhotoID = photoID
        }
        .onChange(of: channel) { _, _ in selected = nil; dragging = nil }
        .onChange(of: store.currentID) { _, _ in selected = nil; dragging = nil }
    }

    private func secondaryButton(_ title: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .medium))
                Text(title).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(disabled ? Color(white: 0.40) : Color.white.opacity(0.88))
            .padding(.horizontal, 9).frame(height: 26)
            .background(disabled ? Color(white: 0.15) : Color(white: 0.22), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(disabled ? 0.04 : 0.10), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var graph: some View {
        let distribution = smoothBins
        return GeometryReader { geometry in
            let rect = CGRect(origin: .zero, size: geometry.size).insetBy(dx: 10, dy: 10)
            Canvas { context, _ in
                // 1. 256 级丝滑面积直方图（彻底告别 64 格俄罗斯方块）
                if let distribution, distribution.count >= 2 {
                    var area = Path()
                    var rim = Path()
                    let step = rect.width / CGFloat(distribution.count - 1)
                    area.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                    for i in 0..<distribution.count {
                        let x = rect.minX + CGFloat(i) * step
                        let y = rect.maxY - CGFloat(distribution[i]) * rect.height * 0.92
                        area.addLine(to: CGPoint(x: x, y: y))
                        if i == 0 { rim.move(to: CGPoint(x: x, y: y)) }
                        else { rim.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    area.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    area.closeSubpath()
                    context.fill(area, with: .color(channel.fillTint.opacity(0.20)))
                    context.stroke(rim, with: .color(channel.fillTint.opacity(0.38)), lineWidth: 1)
                }

                // 2. 4×4 精细参考网格
                for index in 1...3 {
                    let frac = Double(index) / 4
                    let x = rect.minX + rect.width * frac
                    let y = rect.minY + rect.height * frac
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: rect.minY)); line.addLine(to: CGPoint(x: x, y: rect.maxY))
                    line.move(to: CGPoint(x: rect.minX, y: y)); line.addLine(to: CGPoint(x: rect.maxX, y: y))
                    context.stroke(line, with: .color(.white.opacity(0.08)), lineWidth: 0.75)
                }

                // 3. 对角参考虚线
                var reference = Path()
                reference.move(to: location(Self.diagonal[0], in: rect))
                reference.addLine(to: location(Self.diagonal[1], in: rect))
                context.stroke(reference, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))

                // 4. 拖动时的精准十字参考线
                if let active = dragging, points.indices.contains(active), !dragOutside {
                    let pt = location(points[active], in: rect)
                    var cross = Path()
                    cross.move(to: CGPoint(x: pt.x, y: rect.minY)); cross.addLine(to: CGPoint(x: pt.x, y: rect.maxY))
                    cross.move(to: CGPoint(x: rect.minX, y: pt.y)); cross.addLine(to: CGPoint(x: rect.maxX, y: pt.y))
                    context.stroke(cross, with: .color(channel.strokeColor.opacity(0.32)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
                }

                // 5. 真·单调三次样条平滑曲线（Fritsch-Carlson Monotone Cubic Hermite Spline）
                let sampled = Self.monotoneSplineSamples(points, steps: 120)
                var curve = Path()
                if let first = sampled.first {
                    curve.move(to: location(first, in: rect))
                    for pt in sampled.dropFirst() {
                        curve.addLine(to: location(pt, in: rect))
                    }
                }
                context.stroke(curve, with: .color(channel.strokeColor.opacity(0.22)), lineWidth: 4.5)
                context.stroke(curve, with: .color(channel.strokeColor), lineWidth: 1.8)

                // 6. 精细控制点（外白环 + 内实心）
                for (index, node) in points.enumerated() {
                    if index == dragging && dragOutside { continue }
                    let point = location(node, in: rect)
                    let isSel = index == selected
                    let radius: CGFloat = isSel ? 5.0 : 3.8
                    let circle = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                        width: 2 * radius, height: 2 * radius))
                    context.fill(circle, with: .color(isSel ? channel.strokeColor : Color(white: 0.14)))
                    context.stroke(circle, with: .color(isSel ? Color.white : channel.strokeColor), lineWidth: isSel ? 1.8 : 1.5)
                }
            }
            .background(Color(white: 0.095), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .background(InspectorCrosshair(circular: false).allowsHitTesting(false))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                drag(from: value.startLocation, to: value.location, in: rect)
            }.onEnded { _ in
                if let idx = dragging, dragOutside, idx > 0, idx < points.count - 1 {
                    selected = idx
                    deletePoint()
                } else {
                    store.finishEditing()
                }
                dragging = nil
                dragOutside = false
            })
            .onTapGesture(count: 2) {
                if let idx = selected, idx > 0, idx < points.count - 1 {
                    deletePoint()
                }
            }
            .accessibilityLabel(channel.title + "曲线")
            .help("点击曲线添加节点，拖动调整；将节点拖出画框外或双击可删除节点。")
        }
    }

    /// Fritsch-Carlson 单调三次样条插值：完全避免过冲震荡，与 PS / Lightroom 曲线手感一致。
    private static func monotoneSplineSamples(_ pts: [[Double]], steps: Int) -> [[Double]] {
        let sorted = pts.sorted { $0[0] < $1[0] }
        let n = sorted.count
        guard n >= 2 else { return diagonal }
        if n == 2 {
            let x0 = sorted[0][0], y0 = sorted[0][1], x1 = sorted[1][0], y1 = sorted[1][1]
            return (0...steps).map { i in
                let t = Double(i) / Double(steps)
                return [x0 + (x1 - x0) * t, y0 + (y1 - y0) * t]
            }
        }
        var dx = [Double](repeating: 0, count: n - 1)
        var sec = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(1e-5, sorted[i + 1][0] - sorted[i][0])
            sec[i] = (sorted[i + 1][1] - sorted[i][1]) / dx[i]
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = sec[0]
        m[n - 1] = sec[n - 2]
        for i in 1..<(n - 1) {
            if sec[i - 1] * sec[i] <= 0 {
                m[i] = 0
            } else {
                let w1 = 2 * dx[i] + dx[i - 1]
                let w2 = dx[i] + 2 * dx[i - 1]
                m[i] = (w1 + w2) / (w1 / sec[i - 1] + w2 / sec[i])
            }
        }
        for i in 0..<(n - 1) {
            if abs(sec[i]) < 1e-6 {
                m[i] = 0; m[i + 1] = 0
            } else {
                let a = m[i] / sec[i], b = m[i + 1] / sec[i]
                let h = hypot(a, b)
                if h > 3 {
                    let s = 3 / h
                    m[i] = s * a * sec[i]
                    m[i + 1] = s * b * sec[i]
                }
            }
        }
        var out: [[Double]] = []
        out.reserveCapacity(steps + 1)
        var seg = 0
        for s in 0...steps {
            let x = Double(s) / Double(steps)
            while seg < n - 2 && x > sorted[seg + 1][0] { seg += 1 }
            if x <= sorted[0][0] {
                out.append([x, sorted[0][1]])
            } else if x >= sorted[n - 1][0] {
                out.append([x, sorted[n - 1][1]])
            } else {
                let h = dx[seg]
                let t = (x - sorted[seg][0]) / h
                let t2 = t * t, t3 = t2 * t
                let y = (2 * t3 - 3 * t2 + 1) * sorted[seg][1]
                    + (t3 - 2 * t2 + t) * h * m[seg]
                    + (-2 * t3 + 3 * t2) * sorted[seg + 1][1]
                    + (t3 - t2) * h * m[seg + 1]
                out.append([x, min(1, max(0, y))])
            }
        }
        return out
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
               distance(points[nearby], to: start, in: rect) <= 12 {
                dragging = nearby
            } else if let next = points.firstIndex(where: { $0[0] > x }), next > 0, points.count < 12,
                      x > points[next - 1][0] + 0.004, x < points[next][0] - 0.004 {
                updated.insert([x, y], at: next)
                dragging = next
            }
        }
        guard let index = dragging, updated.indices.contains(index) else { return }
        let isInterior = index > 0 && index < updated.count - 1
        let outside = isInterior && !rect.insetBy(dx: -26, dy: -26).contains(end)
        dragOutside = outside
        if outside { return }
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
        var strokeColor: Color {
            switch self {
            case .luma: Color(white: 0.94)
            case .red: Color(red: 0.94, green: 0.36, blue: 0.36)
            case .green: Color(red: 0.34, green: 0.84, blue: 0.50)
            case .blue: Color(red: 0.36, green: 0.66, blue: 0.98)
            }
        }
        var fillTint: Color {
            switch self {
            case .luma: Color(white: 0.72)
            case .red: Color(red: 0.90, green: 0.32, blue: 0.32)
            case .green: Color(red: 0.30, green: 0.80, blue: 0.46)
            case .blue: Color(red: 0.32, green: 0.62, blue: 0.96)
            }
        }
    }
}
