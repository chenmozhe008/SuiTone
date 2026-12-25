import AppKit
import CoreGraphics
import Foundation

/// 画面上那段文字的框。
///
/// 画出来的位置和点击命中的范围必须是同一个矩形：以前命中框是按「估计」算的，
/// 手落在字边上没算中，就被当成点在空白——那一下正好又新建了一个空框。
enum AnnotationTextLayout {
    static let fontWeight: NSFont.Weight = .semibold

    static func fontSize(_ size: CGSize) -> CGFloat { max(12, min(size.width, size.height) / 28) }

    static func font(_ size: CGSize) -> NSFont { .systemFont(ofSize: fontSize(size), weight: fontWeight) }

    /// 框宽按真实排版量出来：一个估算公式照顾不了中文全角、英文半角混排，
    /// 以前「字数 × 字号」的估算把「你好世界再见」截掉一截，后面的字看不见。
    static func fieldWidth(_ item: AIAnnotation, size: CGSize) -> CGFloat {
        let text = item.text.isEmpty ? "输入文字" : item.text
        let measured = (text as NSString).size(withAttributes: [.font: font(size)]).width
        return min(size.width * 0.8, max(56, measured + 16))
    }

    /// 文字从落点往右下排：落点就是框的左上角。
    /// 和 `annotationTextFields` 里的 `.position` 换算一致，改一边就要改另一边。
    static func rect(_ item: AIAnnotation, in size: CGSize) -> CGRect? {
        guard item.kind == "text", let p = item.points.first, p.count == 2 else { return nil }
        return CGRect(x: p[0] * size.width, y: p[1] * size.height,
                      width: fieldWidth(item, size: size) + 8,
                      height: fontSize(size) + 10)
    }

    /// 从后往前找：后画的压在上面，跟画面上的叠放顺序一致。
    static func hitTest(_ point: CGPoint, in size: CGSize, annotations: [AIAnnotation]) -> Int? {
        for index in annotations.indices.reversed() {
            guard let rect = rect(annotations[index], in: size) else { continue }
            if rect.insetBy(dx: -4, dy: -4).contains(point) { return index }
        }
        return nil
    }
}

/// 文字工具上「点一下」到底该做什么。
enum AnnotationTextClick: Equatable {
    case deselect
    /// 只选中：选中状态下直接拖就能挪位置，不会顺手改字。
    case select(Int)
    /// 进输入框改字。
    case edit(Int)
    /// 新建一个空文字框并直接输入。
    case create
}

enum AnnotationTextRules {
    static func isDoubleClick(clickCount: Int, hit: Int, previousHit: Int?) -> Bool {
        clickCount >= 2 && previousHit == hit
    }
    static func isDoubleBlank(clickCount: Int, point: CGPoint, previous: CGPoint?) -> Bool {
        guard clickCount >= 2, let previous else { return false }
        return hypot(point.x - previous.x, point.y - previous.y) <= 8
    }
    /// 单击只选择或取消选择；双击空白新建文字，双击已有文字修改。
    static func click(hit: Int?, doubleTap: Bool) -> AnnotationTextClick {
        guard let hit else { return doubleTap ? .create : .deselect }
        return doubleTap ? .edit(hit) : .select(hit)
    }

    /// 输入结束：空白文字不留空框；有内容就留着选中，接着能拖、能改颜色、能再改字。
    static func shouldDropAfterEditing(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 画布上所有矢量对象（编号标记、画笔、圈选、箭头、涂画、文字）的命中检测、平滑曲线、拖拽移动与包围盒。
enum CanvasMarkHitTest {
    static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func pointInPolygon(_ p: CGPoint, _ poly: [CGPoint]) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let pi = poly[i], pj = poly[j]
            if ((pi.y > p.y) != (pj.y > p.y)) &&
                (p.x < (pj.x - pi.x) * (p.y - pi.y) / ((pj.y - pi.y) == 0 ? 1e-6 : (pj.y - pi.y)) + pi.x) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// 二次贝塞尔中点平滑路径：消除手绘圈选与画笔的折线棱角，在 Retina 屏上呈丝滑矢量曲线。
    static func smoothPath(for pts: [CGPoint], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        if pts.count == 1 {
            path.move(to: first)
            path.addLine(to: first)
            return path
        }
        if pts.count == 2 {
            path.move(to: first)
            path.addLine(to: pts[1])
            if closed { path.closeSubpath() }
            return path
        }
        if closed {
            let startMid = CGPoint(x: (pts.last!.x + first.x) / 2, y: (pts.last!.y + first.y) / 2)
            path.move(to: startMid)
            for i in 0..<pts.count {
                let curr = pts[i]
                let next = pts[(i + 1) % pts.count]
                let mid = CGPoint(x: (curr.x + next.x) / 2, y: (curr.y + next.y) / 2)
                path.addQuadCurve(to: mid, control: curr)
            }
            path.closeSubpath()
        } else {
            path.move(to: first)
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                path.addQuadCurve(to: mid, control: pts[i])
            }
            path.addLine(to: pts.last!)
        }
        return path
    }

    static func markerBadgeAnchor(for part: SelectionPart, in size: CGSize) -> CGPoint {
        if let b = part.box, b.count == 4 {
            return CGPoint(
                x: min(max(b[0] * size.width + 11, 12), max(size.width - 12, 12)),
                y: min(max(b[1] * size.height + 11, 12), max(size.height - 12, 12))
            )
        }
        return CGPoint(x: part.center[0] * size.width, y: part.center[1] * size.height)
    }

    /// 命中编号标记（点标记命中圆心，框标记命中角标/四条边框；非绘制态下也命中框内）。
    static func hitTestMark(_ point: CGPoint, in size: CGSize, parts: [SelectionPart], allowBoxInterior: Bool) -> Int? {
        let tol: CGFloat = 11
        for index in parts.indices.reversed() {
            let part = parts[index]
            guard part.isNumberedAIMarker else { continue }
            let anchor = markerBadgeAnchor(for: part, in: size)
            if hypot(point.x - anchor.x, point.y - anchor.y) <= 15 { return index }
            if let p = part.point, p.count == 2 {
                let c = CGPoint(x: p[0] * size.width, y: p[1] * size.height)
                if hypot(point.x - c.x, point.y - c.y) <= 18 { return index }
            } else if let b = part.box, b.count == 4 {
                let rect = CGRect(x: b[0] * size.width, y: b[1] * size.height,
                                  width: (b[2] - b[0]) * size.width, height: (b[3] - b[1]) * size.height)
                if allowBoxInterior && rect.insetBy(dx: -6, dy: -6).contains(point) { return index }
                let nearH = (point.x >= rect.minX - tol && point.x <= rect.maxX + tol)
                    && (abs(point.y - rect.minY) <= tol || abs(point.y - rect.maxY) <= tol)
                let nearV = (point.y >= rect.minY - tol && point.y <= rect.maxY + tol)
                    && (abs(point.x - rect.minX) <= tol || abs(point.x - rect.maxX) <= tol)
                if nearH || nearV { return index }
            }
        }
        return nil
    }

    /// 命中画布上任意选区/标记对象（编号点、编号框、画笔笔迹、圈选多边形、方框）。
    static func hitTestPart(_ point: CGPoint, in size: CGSize, parts: [SelectionPart], allowBoxInterior: Bool) -> Int? {
        let tol: CGFloat = 11
        for index in parts.indices.reversed() {
            let part = parts[index]
            guard !part.subtract else { continue }
            if part.isNumberedAIMarker {
                let anchor = markerBadgeAnchor(for: part, in: size)
                if hypot(point.x - anchor.x, point.y - anchor.y) <= 15 { return index }
            }
            if let p = part.point, p.count == 2 {
                let c = CGPoint(x: p[0] * size.width, y: p[1] * size.height)
                if hypot(point.x - c.x, point.y - c.y) <= 18 { return index }
            } else if let b = part.box, b.count == 4 {
                let rect = CGRect(x: b[0] * size.width, y: b[1] * size.height,
                                  width: (b[2] - b[0]) * size.width, height: (b[3] - b[1]) * size.height)
                if allowBoxInterior && rect.insetBy(dx: -6, dy: -6).contains(point) { return index }
                let nearH = (point.x >= rect.minX - tol && point.x <= rect.maxX + tol)
                    && (abs(point.y - rect.minY) <= tol || abs(point.y - rect.maxY) <= tol)
                let nearV = (point.y >= rect.minY - tol && point.y <= rect.maxY + tol)
                    && (abs(point.x - rect.minX) <= tol || abs(point.x - rect.maxX) <= tol)
                if nearH || nearV { return index }
            } else if let poly = part.polygon, poly.count >= 3 {
                let pts = poly.map { CGPoint(x: $0[0] * size.width, y: $0[1] * size.height) }
                if pointInPolygon(point, pts) { return index }
                for i in 0..<pts.count {
                    if distanceToSegment(point, pts[i], pts[(i + 1) % pts.count]) <= tol { return index }
                }
            } else if let strokes = part.strokes {
                let radiusPx = max(10, CGFloat(part.radius ?? 0.025) * size.width + 6)
                for stroke in strokes where !stroke.isEmpty {
                    let pts = stroke.map { CGPoint(x: $0[0] * size.width, y: $0[1] * size.height) }
                    if pts.count == 1 {
                        if hypot(point.x - pts[0].x, point.y - pts[0].y) <= radiusPx { return index }
                    } else {
                        for i in 1..<pts.count {
                            if distanceToSegment(point, pts[i - 1], pts[i]) <= radiusPx { return index }
                        }
                    }
                }
            }
        }
        return nil
    }

    /// 命中选中框选标记的 4 个缩放角手柄（nw / ne / sw / se）。
    static func hitTestBoxCorner(_ point: CGPoint, box: [Double], in size: CGSize) -> String? {
        guard box.count == 4 else { return nil }
        let corners: [(String, CGPoint)] = [
            ("nw", CGPoint(x: box[0] * size.width, y: box[1] * size.height)),
            ("ne", CGPoint(x: box[2] * size.width, y: box[1] * size.height)),
            ("sw", CGPoint(x: box[0] * size.width, y: box[3] * size.height)),
            ("se", CGPoint(x: box[2] * size.width, y: box[3] * size.height)),
        ]
        for (id, c) in corners where hypot(point.x - c.x, point.y - c.y) <= 12 {
            return id
        }
        return nil
    }

    static func resizedBox(_ box: [Double], corner: String, to normPoint: [Double]) -> [Double] {
        guard box.count == 4, normPoint.count == 2 else { return box }
        var x0 = box[0], y0 = box[1], x1 = box[2], y1 = box[3]
        let nx = min(1, max(0, normPoint[0])), ny = min(1, max(0, normPoint[1]))
        let minSpan = 0.015
        if corner.contains("w") { x0 = min(x1 - minSpan, nx) }
        if corner.contains("e") { x1 = max(x0 + minSpan, nx) }
        if corner.contains("n") { y0 = min(y1 - minSpan, ny) }
        if corner.contains("s") { y1 = max(y0 + minSpan, ny) }
        return [x0, y0, x1, y1]
    }

    /// 命中选中箭头的起点 (0) 或终点 (1) 控制手柄。
    static func hitTestArrowEndpoint(_ point: CGPoint, item: AIAnnotation, in size: CGSize) -> Int? {
        guard item.kind == "arrow", let first = item.points.first, let last = item.points.last,
              first.count == 2, last.count == 2 else { return nil }
        let p0 = CGPoint(x: first[0] * size.width, y: first[1] * size.height)
        let p1 = CGPoint(x: last[0] * size.width, y: last[1] * size.height)
        if hypot(point.x - p0.x, point.y - p0.y) <= 12 { return 0 }
        if hypot(point.x - p1.x, point.y - p1.y) <= 12 { return 1 }
        return nil
    }

    /// 命中箭头或涂画批注。
    static func hitTestStrokeAnnotation(_ point: CGPoint, in size: CGSize, annotations: [AIAnnotation]) -> Int? {
        let tol: CGFloat = 11
        for index in annotations.indices.reversed() {
            let item = annotations[index]
            guard item.kind == "arrow" || item.kind == "ink", item.points.count >= 2 else { continue }
            let pts = item.points.map { CGPoint(x: $0[0] * size.width, y: $0[1] * size.height) }
            for i in 1..<pts.count {
                if distanceToSegment(point, pts[i - 1], pts[i]) <= tol { return index }
            }
        }
        return nil
    }

    /// 任意选区/标记的画布包围盒（用于摆放悬浮 × 删除按钮）。
    static func partBoundingRect(_ part: SelectionPart, in size: CGSize) -> CGRect? {
        if let b = part.box, b.count == 4 {
            return CGRect(x: b[0] * size.width, y: b[1] * size.height,
                          width: (b[2] - b[0]) * size.width, height: (b[3] - b[1]) * size.height)
        }
        if let p = part.point, p.count == 2 {
            let c = CGPoint(x: p[0] * size.width, y: p[1] * size.height)
            return CGRect(x: c.x - 14, y: c.y - 14, width: 28, height: 28)
        }
        if let poly = part.polygon, !poly.isEmpty {
            let xs = poly.map { $0[0] * size.width }, ys = poly.map { $0[1] * size.height }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            return CGRect(x: x0, y: y0, width: max(16, x1 - x0), height: max(16, y1 - y0))
        }
        if let strokes = part.strokes {
            let all = strokes.flatMap { $0 }
            let xs = all.map { $0[0] * size.width }, ys = all.map { $0[1] * size.height }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            let r = CGFloat(part.radius ?? 0.025) * size.width
            return CGRect(x: max(0, x0 - r), y: max(0, y0 - r), width: max(20, (x1 - x0) + r * 2), height: max(20, (y1 - y0) + r * 2))
        }
        return nil
    }

    /// 批注的画布包围盒（用于画选中边框和角落 × 删除按钮）。
    static func boundingRect(for item: AIAnnotation, in size: CGSize) -> CGRect? {
        if item.kind == "text" { return AnnotationTextLayout.rect(item, in: size) }
        guard !item.points.isEmpty else { return nil }
        let xs = item.points.map { $0[0] * size.width }
        let ys = item.points.map { $0[1] * size.height }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: max(16, maxX - minX), height: max(16, maxY - minY))
    }

    /// 移动一条选区/标记（点、框、圈选、画笔），整体保持相对形状不越界。
    static func movedMark(_ part: SelectionPart, dx: Double, dy: Double) -> SelectionPart {
        var copy = part
        if let p = part.point, p.count == 2 {
            copy.point = [min(1, max(0, p[0] + dx)), min(1, max(0, p[1] + dy))]
        } else if let b = part.box, b.count == 4 {
            let bw = b[2] - b[0], bh = b[3] - b[1]
            let nx0 = min(max(0, 1 - bw), max(0, b[0] + dx))
            let ny0 = min(max(0, 1 - bh), max(0, b[1] + dy))
            copy.box = [nx0, ny0, nx0 + bw, ny0 + bh]
        } else if let poly = part.polygon, !poly.isEmpty {
            let xs = poly.map { $0[0] }, ys = poly.map { $0[1] }
            let cdx = min(1 - (xs.max() ?? 1), max(-(xs.min() ?? 0), dx))
            let cdy = min(1 - (ys.max() ?? 1), max(-(ys.min() ?? 0), dy))
            copy.polygon = poly.map { [$0[0] + cdx, $0[1] + cdy] }
        } else if let strokes = part.strokes {
            let all = strokes.flatMap { $0 }
            guard !all.isEmpty else { return copy }
            let xs = all.map { $0[0] }, ys = all.map { $0[1] }
            let cdx = min(1 - (xs.max() ?? 1), max(-(xs.min() ?? 0), dx))
            let cdy = min(1 - (ys.max() ?? 1), max(-(ys.min() ?? 0), dy))
            copy.strokes = strokes.map { stroke in stroke.map { [$0[0] + cdx, $0[1] + cdy] } }
        }
        return copy
    }

    /// 移动一条批注（文字、箭头、涂画），整体保持形状不越界。
    static func movedAnnotation(_ item: AIAnnotation, dx: Double, dy: Double) -> AIAnnotation {
        var copy = item
        guard !item.points.isEmpty else { return copy }
        let xs = item.points.map { $0[0] }, ys = item.points.map { $0[1] }
        let cdx = min(1 - (xs.max() ?? 1), max(-(xs.min() ?? 0), dx))
        let cdy = min(1 - (ys.max() ?? 1), max(-(ys.min() ?? 0), dy))
        copy.points = item.points.map { [$0[0] + cdx, $0[1] + cdy] }
        return copy
    }
}
