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
            token = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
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
                if store.sharpDetailPoint != nil {
                    store.stopSharpDetail()
                    return true
                }
                return nil
            default: return nil
            }
        }

        /// 返回 true 表示这一下已经处理掉，不再传给系统。
        private func handle(_ event: NSEvent) -> Bool {
            guard let store else { return false }
            if event.type == .keyUp {
                if event.keyCode == 49 && store.spacePanning {
                    store.spacePanning = false
                    return true
                }
                return false
            }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
            // 光标在可见输入框／对话框里：有文字时归文字处理；输入框已隐藏、或输入框为空且按 ←/→ 时仍允许全局键生效。
            if let responder = event.window?.firstResponder ?? NSApp.keyWindow?.firstResponder {
                let isHiddenEditor: Bool = {
                    if let view = responder as? NSView { return view.isHiddenOrHasHiddenAncestor }
                    return false
                }()
                let isEmptyArrow: Bool = {
                    guard event.keyCode == 123 || event.keyCode == 124,
                          NSApp.keyWindow?.attachedSheet == nil else { return false }
                    if let tv = responder as? NSTextView { return tv.string.isEmpty }
                    if let tf = responder as? NSTextField { return tf.stringValue.isEmpty }
                    return false
                }()
                if !isHiddenEditor && !isEmptyArrow && (responder is NSTextView || responder is NSTextField) { return false }
            }
            // 放大画布后按住空格：临时切换抓手拖动画布（PS / Lightroom 手感）。
            if event.keyCode == 49, NSApp.keyWindow?.attachedSheet == nil, store.canvasZoom > 1.05, store.sharpDetailPoint == nil {
                store.spacePanning = true
                return true
            }
            // [ / ] 随时调节画笔粗细（PS / Lightroom 肌肉记忆）。
            if store.repairEnabled && store.repairTool == "brush", NSApp.keyWindow?.attachedSheet == nil {
                if event.keyCode == 33 { // [
                    store.brushSize = max(0.005, store.brushSize - 0.005)
                    return true
                }
                if event.keyCode == 30 { // ]
                    store.brushSize = min(0.08, store.brushSize + 0.005)
                    return true
                }
            }
            if NSApp.keyWindow?.attachedSheet == nil, (!store.controlsBlocked || (store.importing && store.canReviewDuringImport)),
               !store.photos.isEmpty, let handled = lightroomKey(event, store) { return handled }
            switch event.keyCode {
            case 123: if !store.stepVariant(-1) { store.stepPhoto(-1) }; return true   // ←
            case 124: if !store.stepVariant(1) { store.stepPhoto(1) }; return true     // →
            case 51, 117:
                guard NSApp.keyWindow?.attachedSheet == nil, !store.controlsBlocked else { return false }
                if let markIndex = store.selectedMarkIndex, store.selectionParts.indices.contains(markIndex) {
                    store.deleteSelectedMark()
                    return true
                }
                if let index = store.activeAnnotationIndex, store.aiAnnotations.indices.contains(index) {
                    store.deleteActiveAnnotationText()
                    return true
                }
                // 退格键仅删除选中的标记/批注或最后一笔选区，绝不静默删照片（移出图集改用 ⌘⌫ 或右键）。
                return store.deleteLastSelectionPart()
            case 53:
                // Esc：确认卡片挂着时归卡片自己处理，别在这里抢。
                guard !store.cropSwitchPrompt, NSApp.keyWindow?.attachedSheet == nil else { return false }
                return store.escapeCurrent()
            default: return false
            }
        }
    }
}
