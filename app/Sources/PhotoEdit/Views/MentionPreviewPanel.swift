import AppKit

/// 鼠标停在（或点中）输入框里的「图N」图片块上时，浮出来的一张小预览：
/// 图片铺满卡片，左上角一行「图N · 文件名」，和即梦那种「@ 一张图能看见是哪张」一样。
/// 只负责画和摆位置，不接鼠标事件——挡在字上面也不会把输入框的悬停打断。
final class MentionPreviewPanel: NSPanel {
    private let card = MentionPreviewCard()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        contentView = card
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var showingKey: String?
    /// 全景→特写的过渡定时器：动画没放完就切到别处时，得把上一轮的停掉。
    private var zoomTimer: Timer?

    /// 在 `anchor`（屏幕坐标，图片块自己的矩形）正上方弹出；上面放不下就落到下方。
    /// 有全景图时先亮整张照片，0.3 秒内放大到标记特写——即梦点标记就是这样的。
    func show(key: String, image: NSImage, overview: NSImage?, zoomBox: [Double]? = nil, caption: String, above anchor: NSRect) {
        guard let size = Self.cardSize(for: image) else { return }
        card.image = image
        card.overview = overview
        card.zoomBox = zoomBox
        card.caption = caption
        zoomTimer?.invalidate()
        if overview != nil, zoomBox != nil {
            card.appearAt = ProcessInfo.processInfo.systemUptime
            zoomTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.card.needsDisplay = true
                if ProcessInfo.processInfo.systemUptime - self.card.appearAt >= 0.5 { timer.invalidate() }
            }
        } else {
            card.appearAt = 0
        }

        let gap: CGFloat = 8
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + gap)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            if origin.y + size.height > area.maxY {
                origin.y = anchor.minY - size.height - gap
            }
            origin.x = min(max(origin.x, area.minX + 8), area.maxX - size.width - 8)
            origin.y = min(max(origin.y, area.minY + 8), area.maxY - size.height - 8)
        }

        showingKey = key
        card.frame = NSRect(origin: .zero, size: size)
        setFrame(NSRect(origin: origin, size: size), display: true)
        if !isVisible { orderFrontRegardless() } else { card.needsDisplay = true }
    }

    func hide() {
        showingKey = nil
        zoomTimer?.invalidate()
        zoomTimer = nil
        if isVisible { orderOut(nil) }
    }

    /// 预览最多 300×220，按原图比例缩；小图不硬放大，避免糊成马赛克。
    private static func cardSize(for image: NSImage) -> NSSize? {
        let source = image.size
        guard source.width > 1, source.height > 1 else { return nil }
        let maxWidth: CGFloat = 300
        let maxHeight: CGFloat = 220
        let scale = min(maxWidth / source.width, maxHeight / source.height, 1)
        let size = NSSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
        guard size.width >= 40, size.height >= 40 else { return nil }
        return size
    }
}

final class MentionPreviewCard: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    /// 全景（整张照片）：show 的头 0.3 秒先画它，特写再放大淡入。
    var overview: NSImage?
    var zoomBox: [Double]?
    var caption = "" { didSet { needsDisplay = true } }
    /// show 的时刻（系统时钟）：0 表示没有过渡，直接画特写。
    var appearAt: TimeInterval = 0

    private static let corner: CGFloat = 10
    private static let captionFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    /// 全景→特写的时长，跟即梦的「迅速放大」一个节奏。
    private static let zoomDuration: TimeInterval = 0.45

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let bounds = self.bounds
        context.saveGState()
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil))
        context.clip()
        NSColor(white: 0.13, alpha: 1).setFill()
        bounds.fill()

        let progress = appearAt == 0 ? 1
            : min(1, max(0, (ProcessInfo.processInfo.systemUptime - appearAt) / Self.zoomDuration))
        if let overview, let zoomBox, zoomBox.count == 4 {
            let start = Self.aspectFit(overview.size, in: bounds)
            let boxWidth = max(0.01, zoomBox[2] - zoomBox[0])
            let boxHeight = max(0.01, zoomBox[3] - zoomBox[1])
            let scale = min(bounds.width / (overview.size.width * boxWidth), bounds.height / (overview.size.height * boxHeight))
            let endSize = NSSize(width: overview.size.width * scale, height: overview.size.height * scale)
            let end = NSRect(x: bounds.midX - endSize.width * (zoomBox[0] + zoomBox[2]) / 2,
                             y: bounds.midY - endSize.height * (1 - (zoomBox[1] + zoomBox[3]) / 2),
                             width: endSize.width, height: endSize.height)
            let eased = 1 - pow(1 - progress, 3)
            let rect = NSRect(x: start.minX + (end.minX - start.minX) * eased,
                              y: start.minY + (end.minY - start.minY) * eased,
                              width: start.width + (end.width - start.width) * eased,
                              height: start.height + (end.height - start.height) * eased)
            overview.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else if progress < 1, let overview {
            // 第一步：整张照片完整地摆进来（不裁边），先让人知道标记在整个画面哪儿。
            overview.draw(in: Self.aspectFit(overview.size, in: bounds), from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        if (zoomBox == nil || overview == nil), let image {
            // 特写从 88% 放大到位、逐渐盖过全景：一眼「咻」地凑近标记。
            let inset = bounds.width * 0.06 * (1 - progress)
            let rect = bounds.insetBy(dx: inset, dy: bounds.height * 0.06 * (1 - progress))
            context.setAlpha(progress)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                       respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            context.setAlpha(1)
        }
        drawCaption(in: bounds)
        context.restoreGState()

        NSColor(white: 1, alpha: 0.16).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                  xRadius: Self.corner, yRadius: Self.corner)
        border.lineWidth = 1
        border.stroke()
    }

    /// 整图完整放进卡片（不裁不变形），剩下的是深底。
    static func aspectFit(_ source: NSSize, in rect: NSRect) -> NSRect {
        guard source.width > 0, source.height > 0 else { return rect }
        let scale = min(rect.width / source.width, rect.height / source.height)
        let size = NSSize(width: source.width * scale, height: source.height * scale)
        return NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// 左下角一枚深色小胶囊，照片再亮也压得住字。
    private func drawCaption(in bounds: NSRect) {
        guard !caption.isEmpty else { return }
        let font = Self.captionFont
        let inset: CGFloat = 8
        let padding = NSSize(width: 8, height: 3)
        let limit = bounds.width - inset * 2 - padding.width * 2

        var text = caption as NSString
        var size = text.size(withAttributes: [.font: font])
        if size.width > limit, limit > 20 {
            var cut = caption
            while !cut.isEmpty {
                cut = String(cut.dropLast())
                let candidate = (cut + "…") as NSString
                let width = candidate.size(withAttributes: [.font: font]).width
                if width <= limit { text = candidate; size = NSSize(width: width, height: size.height); break }
            }
        }

        let capsule = NSRect(x: inset, y: inset,
                             width: min(size.width + padding.width * 2, bounds.width - inset * 2),
                             height: size.height + padding.height * 2)
        NSColor(white: 0, alpha: 0.62).setFill()
        NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2).fill()
        text.draw(at: NSPoint(x: capsule.minX + padding.width, y: capsule.minY + padding.height),
                  withAttributes: [.font: font, .foregroundColor: NSColor.white])
    }
}
