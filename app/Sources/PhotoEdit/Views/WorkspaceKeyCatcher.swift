import AppKit
import SwiftUI

/// 窗口级按键补充：←/→ 换照片、⌫ 删掉最后一笔选区、P/X/U 标记、G/D 切网格和单张。
///
/// 这两类键不能做成菜单快捷键：菜单里的「无修饰键」等价键会连输入框一起吃掉，
/// 在对话框里打不了字。所以挂在窗口上，先看一眼光标在不在输入里，再决定要不要接。
struct WorkspaceKeyCatcher: NSViewRepresentable {
    let store: WorkspaceStore

    func makeNSView(context: Context) -> NSView {
        context.coordinator.store = store
        context.coordinator.install()
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.store = store }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }

    @MainActor
    final class Coordinator {
        var store: WorkspaceStore?
        private var token: Any?

        func install() {
            guard token == nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }

        func remove() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }

        /// 返回 true 表示这一下已经处理掉，不再传给系统。
        private func handle(_ event: NSEvent) -> Bool {
            guard let store, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
            // 光标在输入框／对话框里：方向键挪光标、删除键删字，都归文字处理。
            if let responder = event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder,
               responder is NSTextView || responder is NSTextField || responder is NSTextFieldCell { return false }
            if NSApp.keyWindow?.attachedSheet == nil, !store.controlsBlocked, ["adjust", "chat"].contains(store.inspectorTab), !store.photos.isEmpty {
                switch event.keyCode {
                case 35: store.mark(picked: true, excluded: false); return true   // P
                case 7: store.mark(picked: false, excluded: true); return true    // X
                case 32: store.mark(picked: false, excluded: false); return true  // U
                case 5: store.grid = true; return true                            // G
                case 2: store.grid = false; return true                           // D
                default: break
                }
            }
            switch event.keyCode {
            case 123: store.stepPhoto(-1); return true          // ←
            case 124: store.stepPhoto(1); return true           // →
            case 51, 117:
                if store.annotationEditingEnabled, let index = store.activeAnnotationIndex,
                   store.aiAnnotations.indices.contains(index), store.aiAnnotations[index].kind == "text" {
                    store.deleteActiveAnnotationText()
                    return true
                }
                return store.deleteLastSelectionPart() // ⌫ / ⌦
            case 53:
                // Esc：确认卡片挂着时归卡片自己处理，别在这里抢。
                guard !store.cropSwitchPrompt, NSApp.keyWindow?.attachedSheet == nil else { return false }
                return store.escapeCurrent()
            default: return false
            }
        }
    }
}
