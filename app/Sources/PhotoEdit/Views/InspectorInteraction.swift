import AppKit
import SwiftUI

// ZStack 内的非当前页仍然存活。除 SwiftUI 命中测试外，也同步原生控件的可见性。
private struct InspectorPanelActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var inspectorPanelActive: Bool {
        get { self[InspectorPanelActiveKey.self] }
        set { self[InspectorPanelActiveKey.self] = newValue }
    }
}

extension View {
    func inspectorPanel(active: Bool) -> some View {
        environment(\.inspectorPanelActive, active)
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }

    /// 仅在当前激活的右栏页允许选中文本，避免隐藏页的 AppKit I-beam 光标区域穿透到「调整 / 人像」滑块上。
    func inspectorTextSelection() -> some View {
        modifier(InspectorTextSelectionModifier())
    }
}

private struct InspectorTextSelectionModifier: ViewModifier {
    @Environment(\.inspectorPanelActive) private var active

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content.textSelection(.enabled)
        } else {
            content.textSelection(.disabled)
        }
    }
}

extension NSScrollView {
    func showInspectorEditor(_ active: Bool) {
        // 同时隐藏容器与编辑器本身，彻底撤销 AppKit 的 I 形光标和追踪区，同时保留文字与滚动位置。
        if isHidden != !active {
            isHidden = !active
            window?.invalidateCursorRects(for: self)
        }
        guard let editor = documentView as? NSTextView else { return }
        if editor.isHidden != !active {
            editor.isHidden = !active
            window?.invalidateCursorRects(for: editor)
        }
    }
}

/// 只有可编辑、可见的画布使用十字光标，鼠标事件仍交给 SwiftUI 手势。
struct InspectorCrosshair: NSViewRepresentable {
    let circular: Bool
    @Environment(\.inspectorPanelActive) private var panelActive
    @Environment(\.isEnabled) private var enabled

    func makeNSView(context: Context) -> Region {
        let region = Region()
        region.circular = circular
        return region
    }

    func updateNSView(_ region: Region, context: Context) {
        region.active = panelActive && enabled
    }

    final class Region: NSView {
        var circular = false
        var active = false {
            didSet {
                if oldValue != active {
                    window?.invalidateCursorRects(for: self)
                    if !active { NSCursor.arrow.set() }
                }
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { window?.invalidateCursorRects(for: self) }
            super.viewWillMove(toWindow: newWindow)
        }

        override func removeFromSuperview() {
            window?.invalidateCursorRects(for: self)
            super.removeFromSuperview()
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            let visible = visibleRect.intersection(bounds)
            guard active, !isHiddenOrHasHiddenAncestor, !visible.isEmpty else { return }
            guard circular else {
                addCursorRect(visible, cursor: .crosshair)
                return
            }
            // 光标区只能是矩形；按色轮的水平弦裁切，四角和滚出画面的部分不抢光标。
            let radius = min(bounds.width, bounds.height) * 0.5
            for y in stride(from: visible.minY, to: visible.maxY, by: 1) {
                let dy = y + 0.5 - bounds.midY
                let dx = sqrt(max(0, radius * radius - dy * dy))
                let strip = NSRect(x: bounds.midX - dx, y: y, width: dx * 2, height: 1)
                    .intersection(visible)
                if !strip.isEmpty { addCursorRect(strip, cursor: .crosshair) }
            }
        }
    }
}
