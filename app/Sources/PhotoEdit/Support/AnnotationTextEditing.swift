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
