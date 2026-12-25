import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PhotoEditApp: App {
    init() {
        if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let icon = NSImage(contentsOfFile: path) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var store = WorkspaceStore()
    @StateObject private var updates = UpdateChecker()

    var body: some Scene {
        WindowGroup(AppIdentity.windowTitle, id: "workspace") {
            ContentView(store: store)
                .environmentObject(updates)
                .preferredColorScheme(.dark)
                .task { updates.checkIfDue(); await store.start() }
                .onOpenURL { url in
                    // 调整记录用自己的 .suitone；旧版存的 .photoedit 也照旧能打开。
                    if ["suitone","photoedit"].contains(url.pathExtension) {store.openProject(url)}
                    else {store.importURLs([url])}
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.flushLibrary()
                }
        }
        .defaultSize(width: 1360, height: 880)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutMenu(updates: updates)
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { store.settingsTab = "general" }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("新建图集…") { store.startFreshWorkspace() }.keyboardShortcut("n")
                Button("导入照片…") { store.chooseImport() }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("自动导入设置…") { store.showAutoImport = true }
                Button("添加参考图…") { store.chooseImport(reference: true) }.keyboardShortcut("r", modifiers: [.command,.option,.shift])
                Divider()
                Button("打开调整记录…") { store.openProject() }.disabled(store.busy)
                Button("保存调整记录…") { store.saveProject() }.keyboardShortcut("s").disabled(store.photos.isEmpty)
                Button("在 Photoshop 中编辑") { store.editInPhotoshop() }.keyboardShortcut("e").disabled(store.current == nil || store.controlsBlocked)
                Button("导出照片…") { store.showExportOptions = true }.keyboardShortcut("e",modifiers:[.command,.shift]).disabled(store.targets.isEmpty || store.controlsBlocked)
                Divider()
                Button(store.selectedIDs.count > 1 ? "从图集移除所选照片…" : "从图集移除当前照片…") {
                    store.requestRemoveSelectedPhotos()
                }.keyboardShortcut(.delete, modifiers: .command).disabled((store.currentID == nil && store.currentAlbumID == nil) || store.controlsBlocked || store.chatting)
                Button("移除当前图集…") {
                    if let album = store.currentAlbum { store.requestRemoveAlbum(album) }
                }.keyboardShortcut(.delete, modifiers: [.command, .shift]).disabled(store.currentAlbum == nil || store.controlsBlocked || store.chatting)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("复制调色参数") { store.copyAdjustments() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(store.current == nil)
                Button("粘贴调色参数") { store.pasteAdjustments() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(store.copiedLook == nil || store.targets.isEmpty || store.controlsBlocked)
            }
            CommandGroup(before: .toolbar) {
                Button("放大画布") { withAnimation(.easeOut(duration: 0.14)) { store.zoomIn() } }
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(store.current == nil || store.grid || store.inspectorTab == "crop")
                Button("缩小画布") { withAnimation(.easeOut(duration: 0.14)) { store.zoomOut() } }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(store.current == nil || store.grid || store.inspectorTab == "crop")
                Button("适应窗口") { withAnimation(.easeOut(duration: 0.14)) { store.resetCanvasZoom() } }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(store.current == nil || store.grid || store.inspectorTab == "crop")
                Button("整图的 2 倍") { withAnimation(.easeOut(duration: 0.14)) { store.zoomToDetail() } }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(store.current == nil || store.grid || store.inspectorTab == "crop")
                Divider()
            }
            CommandGroup(replacing: .undoRedo) {
                Button("撤销") { store.undoCommand() }.keyboardShortcut("z").disabled(!store.canUndo || store.undoBlocked)
                Button("重做") { store.redoCommand() }.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!store.canRedo || store.redoBlocked)
                Divider()
                // 和 Photoshop 一样：⌘[ 退一步、⌘] 进一步，不用记 ⌘⇧Z。
                Button("上一步") { store.undoCommand() }.keyboardShortcut("[")
                Button("下一步") { store.redoCommand() }.keyboardShortcut("]")
            }
            CommandGroup(after: .toolbar) {
                Button("完成当前操作") { _ = store.escapeCurrent() }.keyboardShortcut(.cancelAction)
            }
            CommandGroup(replacing: .help) {
                Button("快捷键") { store.showShortcuts = true }.keyboardShortcut("/")
            }
            CommandMenu("照片") {
                Button("显示／隐藏原图") { store.toggleOriginal() }.keyboardShortcut("\\",modifiers:[])
                Button("保存快照") { store.snapshot() }.keyboardShortcut("k").disabled(store.current == nil)
                Button("选择全部照片") { store.selectedIDs = Set(store.visiblePhotos.map(\.id)) }.keyboardShortcut("a")
                Button("取消全选") { if let id = store.currentID { store.selectedIDs = [id] } }.keyboardShortcut("d")
                Button("筛片建议…") { store.showCull = true }.disabled(store.photos.count < 2 || store.controlsBlocked)
                Divider()
                Button("自动调整") { store.autoAdjust("light"); store.autoAdjust("color") }.keyboardShortcut("u").disabled(store.current == nil || store.controlsBlocked)
                Button("复原原图…") { store.requestResetToOriginal() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(store.targets.isEmpty || store.controlsBlocked)
                Divider()
                Button("同步设置…") { store.showSyncOptions = true }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(store.targets.count < 2 || store.controlsBlocked)
                Button("匹配曝光") { store.matchExposure() }.keyboardShortcut("m", modifiers: [.command, .option, .shift]).disabled(store.targets.count < 2 || store.controlsBlocked)
                Button("拷贝设置") { store.copySettings() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(store.current == nil || store.controlsBlocked)
                Button("粘贴设置") { store.pasteSettings() }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(store.copiedSettings == nil || store.targets.isEmpty || store.controlsBlocked)
                Divider()
                Button(store.showLibrary ? "隐藏图集栏" : "显示图集栏") { store.showLibrary.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }
        // 单独的窗口：可以拉大、全屏，也不挡住修图。
        Window("从网页导入", id: "web-import") {
            WebImportSheet(controller: store.webImport).preferredColorScheme(.dark)
        }
        .defaultSize(width: 1560, height: 980)
        // 筛片建议：独立可拖动、可缩放窗口，自带原生关闭按钮，绝不卡死主界面。
        Window("筛片建议", id: "cull") {
            CullSheet(store: store)
                .preferredColorScheme(.dark)
                .tint(Color(red: 0.20, green: 0.49, blue: 0.75))
        }
        .defaultSize(width: 1180, height: 780)
        Window("关于随心 AI 修图", id: "about") {
            AboutView().environmentObject(updates).preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
    }
}

private struct AboutMenu: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var updates: UpdateChecker
    var body: some View {
        Button("关于随心 AI 修图") { AboutState.shared.tab = .intro; openWindow(id: "about") }
        Button("检查更新…") { updates.checkFromMenu() }
        Button("反馈") { AboutState.shared.tab = .feedback; openWindow(id: "about") }
    }
}
