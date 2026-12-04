import AppKit
import SwiftUI

/// 窗口级按键补充：←/→ 换照片、⌫ 删掉最后一笔选区，以及和 Lightroom 一样的单键。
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

        /// 和 Lightroom 一样的单键。工具页里只留切工具的键，P、X 这些不在画选区时误触。
        private func lightroomKey(_ event: NSEvent, _ store: WorkspaceStore) -> Bool? {
            if !store.importing {
                switch event.keyCode {
                case 15: store.inspectorTab = "crop"; return true             // R
                case 12: store.inspectorTab = "repair"; return true           // Q
                default: break
                }
            }
            guard ["adjust", "chat"].contains(store.inspectorTab) else { return nil }
            let advance = event.modifierFlags.contains(.capsLock)
            switch event.keyCode {
            case 35: store.mark(picked: true, excluded: false, advance: advance); return true   // P
            case 7: store.mark(picked: false, excluded: true, advance: advance); return true    // X
            case 32: store.mark(picked: false, excluded: false, advance: advance); return true  // U
            case 5: store.grid = true; return true                                              // G
            case 2, 14: store.grid = false; return true                                         // D、E
            case 16:                                                                            // Y
                if store.compareAvailable {
                    store.stopSharpDetail()
                    store.grid = false; store.splitCompare.toggle()
                }
                return true
            case 49:                                                                            // 空格
                guard store.sharpDetailPoint != nil else { return nil }
                store.stopSharpDetail()
                return true
            default: return nil
            }
        }

        /// 返回 true 表示这一下已经处理掉，不再传给系统。
        private func handle(_ event: NSEvent) -> Bool {
            guard let store, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
            // 光标在输入框／对话框里：有文字时归文字处理；输入框为空且按 ←/→ 时仍允许切换照片。
            if let responder = event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder {
                let isEmptyArrow: Bool = {
                    guard event.keyCode == 123 || event.keyCode == 124,
                          NSApp.keyWindow?.attachedSheet == nil else { return false }
                    if let tv = responder as? NSTextView { return tv.string.isEmpty }
                    if let tf = responder as? NSTextField { return tf.stringValue.isEmpty }
                    return false
                }()
                if !isEmptyArrow && (responder is NSTextView || responder is NSTextField) { return false }
            }
            if NSApp.keyWindow?.attachedSheet == nil, (!store.controlsBlocked || (store.importing && store.canReviewDuringImport)),
               !store.photos.isEmpty, let handled = lightroomKey(event, store) { return handled }
            switch event.keyCode {
            case 123: if !store.stepVariant(-1) { store.stepPhoto(-1) }; return true   // ←
            case 124: if !store.stepVariant(1) { store.stepPhoto(1) }; return true     // →
            case 51, 117:
                guard NSApp.keyWindow?.attachedSheet == nil, !store.controlsBlocked else { return false }
                if store.annotationEditingEnabled, let index = store.activeAnnotationIndex,
                   store.aiAnnotations.indices.contains(index), store.aiAnnotations[index].kind == "text" {
                    store.deleteActiveAnnotationText()
                    return true
                }
                if store.deleteLastSelectionPart() { return true }
                guard let id = store.currentID else { return false }
                store.removePhotoFromAlbum(id)
                return true
            case 53:
                // Esc：确认卡片挂着时归卡片自己处理，别在这里抢。
                guard !store.cropSwitchPrompt, NSApp.keyWindow?.attachedSheet == nil else { return false }
                return store.escapeCurrent()
            default: return false
            }
        }
    }
}
