import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @State private var showingHistory = false
    private var resetTitle: String {
        store.targets.count > 1 ? "把所选的 \(store.targets.count) 张照片复原成原图？" : "把这张照片复原成原图？"
    }
    private func pickTool(_ name: String) {
        if store.floatingEditOpen { store.closeFloatingEdit() }
        store.inspectorTab = store.inspectorTab == name ? store.lastMainTab : name
    }
    private func tbChip(_ title: String, _ icon: String, _ isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .medium))
                Text(title).font(.system(size: 12, weight: isOn ? .semibold : .medium)).fixedSize()
            }
            .fixedSize()
            .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.84))
            .padding(.horizontal, 8.5).frame(height: 26)
            .background(isOn ? Color.white.opacity(0.20) : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.7))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
    var body: some View {
        VStack(spacing: 0) {
            engravedLine
            HStack(spacing: 0) {
                if store.showLibrary {
                    LibrarySidebar(store: store).frame(width: 208)
                    engravedVLine
                }
                if store.showPhotoLiveReview {
                    PhotoLiveReviewPanel(store: store)
                } else if store.photos.isEmpty {
                    WelcomeView(store: store)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            if store.grid { ComparisonGrid(store: store) }
                            else if let photo = store.current, photo.isMissing { MissingPhotoView(name: photo.imported.name) }
                            else {
                                PhotoCanvas(store: store)
                                    .background(store.canvasBackgroundColor)
                            }
                            engravedLine
                            FilmstripView(store: store)
                                .frame(minHeight: store.filmstripCollapsed ? 34 : 132,
                                       idealHeight: store.filmstripCollapsed ? 34 : 138,
                                       maxHeight: store.filmstripCollapsed ? 34 : 152)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        InspectorSplitter(width: $store.inspectorWidth)
                        InspectorView(store: store)
                            .frame(width: store.inspectorWidth)
                            .disabled(store.current?.isMissing == true)
                    }
                }
            }
            engravedLine
            WorkspaceStatus(store: store)
        }
        .frame(minWidth: 1140, minHeight: 720)
        .background(Color(white: 0.115))
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { store.showLibrary.toggle() } label: {
                    Label("图集", systemImage: "sidebar.left")
                }.help("显示或隐藏图集栏")
                Button { store.chooseImport() } label: {
                    Label("导入", systemImage: "plus")
                }.disabled(store.controlsBlocked).help("添加照片或文件夹")
                Button { store.showPhotoLive = true } label: {
                    HStack(spacing: 4) {
                        if store.photoLiveState.running {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                        }
                        Image(systemName: "dot.radiowaves.left.and.right")
                        Text(store.photoLiveState.running ? "直播中" : "照片直播")
                    }
                }.help("打开照片直播批量快修与热文件夹")
            }
            ToolbarItem(placement: .principal) {
                if !store.photos.isEmpty && !store.showPhotoLiveReview {
                    HStack(spacing: 2) {
                        tbChip("原图", "circle.lefthalf.filled", store.showOriginal, help: "显示或隐藏原图（\\）") {
                            store.toggleOriginal()
                        }
                        .disabled(store.current == nil || store.grid || store.inspectorTab == "crop")
                        tbChip("对比", "rectangle.split.2x1", store.splitCompare && !store.grid,
                               help: store.compareAvailable ? "左右滑动对比原图与调整后（Y）" : "请先完成当前工具") {
                            store.toggleCompare()
                        }
                        .disabled(!store.compareAvailable)
                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 0.75, height: 14)
                            .padding(.horizontal, 4)
                        tbChip("裁切", "crop.rotate", store.inspectorTab == "crop", help: "裁切、旋转与拉直") { pickTool("crop") }
                            .disabled(store.controlsBlocked)
                        tbChip("移除", "bandage", store.inspectorTab == "repair", help: "移除杂物") { pickTool("repair") }
                            .disabled(store.controlsBlocked && store.inspectorTab != "repair")
                        tbChip("抠图", "scissors", store.inspectorTab == "cutout", help: "主体抠图另存 PNG") { pickTool("cutout") }
                            .disabled(store.controlsBlocked)
                        tbChip("画质", "wand.and.stars", store.inspectorTab == "quality", help: "降噪与超分放大") { pickTool("quality") }
                            .disabled(store.controlsBlocked)
                    }
                    .padding(.horizontal, 4)
                    .fixedSize()
                    .disabled(store.current?.isMissing == true)
                }
            }
            ToolbarItem(placement: .automatic) {
                if !store.photos.isEmpty && !store.showPhotoLiveReview {
                    HStack(spacing: 6) {
                        CanvasZoomMenu(store: store)
                        HStack(spacing: 2) {
                            Button { store.grid = false } label: {
                                Image(systemName: "rectangle").font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(!store.grid ? Color.white : Color.white.opacity(0.62))
                                    .frame(width: 28, height: 24)
                                    .background(!store.grid ? Color.white.opacity(0.20) : Color.clear, in: Capsule())
                                    .contentShape(Capsule())
                            }.buttonStyle(.plain)
                            Button { store.closeFloatingEdit(); store.grid = true; store.refreshGrid() } label: {
                                Image(systemName: "square.grid.2x2").font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(store.grid ? Color.white : Color.white.opacity(0.62))
                                    .frame(width: 28, height: 24)
                                    .background(store.grid ? Color.white.opacity(0.20) : Color.clear, in: Capsule())
                                    .contentShape(Capsule())
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 2)
                        .frame(height: 26)
                        .disabled(store.inspectorTab == "repair")
                        .help("单张／网格预览")
                    }
                    .padding(.horizontal, 4)
                    .fixedSize()
                    .disabled(store.current?.isMissing == true)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.photos.isEmpty {
                    Button { store.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("撤销（⌘Z）").disabled(!store.canUndo || store.undoBlocked)
                    Button { store.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                        .help("重做（⇧⌘Z）").disabled(!store.canRedo || store.redoBlocked)
                    Button { showingHistory.toggle() } label: { Image(systemName: "clock.arrow.circlepath") }
                        .help("调整历史")
                        .popover(isPresented: $showingHistory, arrowEdge: .bottom) {
                            HistoryPanel(store: store).frame(width: 260, height: 350)
                        }
                    Button { store.requestResetToOriginal() } label: { Image(systemName: "arrow.counterclockwise") }
                        .help("复原成原图").disabled(store.targets.isEmpty || store.controlsBlocked)
                    Button { store.showExportOptions = true } label: {
                        Text(store.targets.count > 999 ? "导出 999+" : "导出 \(store.targets.count)")
                            .monospacedDigit().lineLimit(1).frame(width: 76)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("导出 \(store.targets.count) 张照片")
                    .disabled(store.targets.isEmpty || store.controlsBlocked)
                    .help("导出 \(store.targets.count) 张照片（⇧⌘E）")
                }
            }
        }
        .sheet(item: $store.pendingRemoval) { pending in
            RemovalConfirmDialog(
                pending: pending,
                cancel: { store.pendingRemoval = nil },
                confirm: { store.confirmPendingRemoval() }
            )
        }
        .tint(Color(red: 0.32, green: 0.65, blue: 0.96))
        // 裁切页按回车＝点「确定」：SwiftUI 的 default action 在有 ScrollView 的右栏里
        // 经常抢不到，直接接键盘事件最稳。
        .background(ReturnKeyCatcher { event in
            // 确认卡片挂着的时候，回车＝「应用并切换」，Esc＝取消。
            if store.cropSwitchPrompt {
                if event.keyCode == 53 { store.cancelCropSwitch(); return true }
                guard event.keyCode == 36 || event.keyCode == 76 else { return false }
                store.confirmCropSwitch(apply: true)
                return true
            }
            guard store.inspectorTab == "crop", store.cropEditing, !store.controlsBlocked else { return false }
            guard event.keyCode == 36 || event.keyCode == 76 else { return false }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
            // 正在打字（输入框、重命名）时回车归输入框，不要抢。
            if let window = event.window, window.firstResponder is NSTextView { return false }
            store.finishCrop()
            return true
        })
        .overlay {
            if store.cropSwitchPrompt { CropSwitchDialog(store: store) }
        }
        // ←/→ 换照片、⌫ 删掉最后一笔选区：只在光标不在输入框时接管。
        .background(WorkspaceKeyCatcher(store: store))
        .onChange(of: store.sharpDetailInput) { _, _ in store.refreshSharpDetail() }
        .onChange(of: store.grid) { _, grid in if grid { store.stopSharpDetail() } }
        .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .sheet(isPresented: $store.showSyncOptions) { SyncSheet(store: store).preferredColorScheme(.dark) }
        .onChange(of: store.showWebImport) { _, show in
            if show { openWindow(id: "web-import"); store.showWebImport = false }
        }
        .onChange(of: store.showCull, initial: true) { _, show in
            if show { openWindow(id: "cull"); store.showCull = false }
        }
        .onChange(of: store.photos.count) { _, _ in store.scheduleCullForNewPhotos() }
        .sheet(isPresented: $store.showShortcuts) { ShortcutsSheet().preferredColorScheme(.dark) }
        .sheet(isPresented: $store.showAutoImport) { AutoImportSheet(store: store).preferredColorScheme(.dark) }
        .sheet(isPresented: $store.showPhotoLive) { PhotoLiveSheet(store:store).preferredColorScheme(.dark) }
        .sheet(isPresented: $store.showExportOptions) { ExportSheet(store: store).preferredColorScheme(.dark) }
        .sheet(isPresented: $store.showExportFailures) { ExportFailureSheet(store: store).preferredColorScheme(.dark) }
        .sheet(isPresented: Binding(get: { store.settingsTab != nil }, set: { if !$0 { store.settingsTab = nil } })) {
            SettingsSheet(store: store)
        }
        .onChange(of: store.overlay) { _, value in if !value.isEmpty && store.analysis == nil { store.loadAnalysis() } }
    }
    private var engravedLine: some View {
        Rectangle().fill(Color.black.opacity(0.68)).frame(height: 1)
    }

    private var engravedVLine: some View {
        Rectangle().fill(Color.black.opacity(0.68)).frame(width: 1)
    }
}

/// 精确控制右栏宽度的可拖拽分隔条（280~460pt，默认 304pt，彻底解决 HSplitView 乱撑宽问题）。
private struct InspectorSplitter: View {
    @Binding var width: CGFloat
    @State private var hovering = false
    @State private var dragStart: CGFloat?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.68)).frame(width: 1)
            if hovering || dragStart != nil {
                Rectangle().fill(Color(red: 0.36, green: 0.68, blue: 0.90).opacity(0.65)).frame(width: 2)
            }
        }
        .frame(width: 5)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    if dragStart == nil { dragStart = width }
                    let proposed = (dragStart ?? width) - value.translation.width
                    width = min(480, max(300, proposed))
                }
                .onEnded { _ in dragStart = nil }
        )
        .help("左右拖动调整右栏宽度")
    }
}

private struct WorkspaceStatus: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var updates: UpdateChecker
    var body: some View {
        HStack(spacing: 8) {
            Button { store.settingsTab = "general" } label: {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }.buttonStyle(.plain).help("打开偏好设置（⌘,）")
            Button { AboutState.shared.tab = .intro; openWindow(id: "about") } label: {
                Label("关于", systemImage: "info.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }.buttonStyle(.plain).help("关于随心 AI 修图")
            switch updates.phase {
            case .downloading(let fraction):
                ProgressView(value: fraction).frame(width: 55).controlSize(.mini)
                Text("\(Int(fraction * 100))%").font(.callout).monospacedDigit()
            case .installing:
                ProgressView().controlSize(.mini)
                Text("正在安装").font(.callout)
            case .idle:
                if let release = updates.available {
                    Button { updates.startUpdate(hasOpenWork: !store.photos.isEmpty) } label: {
                        Label("新版本 \(release.version)", systemImage: "arrow.down.circle.fill")
                            .font(.callout.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).foregroundStyle(.cyan)
                }
            }
            Divider().frame(height: 16)
            if store.busy || store.rendering || store.batchProgress { ProgressView().controlSize(.mini) }
            Text(store.status).font(.caption).lineLimit(1)
            if store.importing && store.canReviewDuringImport {
                Text("可先调整已导入的单张").font(.caption).foregroundStyle(.secondary)
            }
            if store.batchProgress {
                if store.progressTotal > 0 {
                    ProgressView(value: Double(store.progressDone), total: Double(store.progressTotal))
                        .frame(width: 90).controlSize(.mini)
                    Text("\(store.progressDone)/\(store.progressTotal)").font(.caption).monospacedDigit()
                }
                Button("停止") { store.stopBatch() }.font(.caption).buttonStyle(.link)
            }
            Spacer()
            if store.cullBackgroundEnabled && store.cullAnalysisRunning {
                Text("后台筛片 \(store.cullProgress)/\(store.photos.count)")
                    .font(.caption).monospacedDigit().lineLimit(1)
                Button("停止筛片") { store.setCullBackground(false) }.font(.caption).buttonStyle(.link)
            }
            if store.photoLiveState.running {
                Text(store.photoLiveState.paused ? "收片暂停" : (store.photoLiveState.active == 0 ? "收片中" : "后台处理 \(store.photoLiveState.active) 张")).font(.caption)
                Text("本地成片 \(store.photoLiveLocallyExported)").font(.caption).foregroundStyle(.secondary)
                if (store.photos.isEmpty || store.showPhotoLiveReview) && !store.photoLiveReview.isEmpty {
                    Button("待复核 \(store.photoLiveReview.count)") { store.showPhotoLiveReview.toggle() }
                        .font(.caption).buttonStyle(.link)
                }
                Button("照片直播") { store.showPhotoLive=true }.font(.caption).buttonStyle(.link)
            }
            if store.autoImport.enabled {
                Text("自动导入：\((store.autoImport.folder as NSString).lastPathComponent)，已处理 \(store.autoImportCount) 张").font(.caption).lineLimit(1)
                Button("停止") { store.updateAutoImport({ var s = store.autoImport; s.enabled = false; return s }()) }.font(.caption).buttonStyle(.link)
            }
            if let path = store.lastExport {
                Button("显示导出") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path) }
                    .font(.caption).buttonStyle(.link)
            }
            if let report = store.exportFailureReport {
                Button("查看 \(report.issues.count) 张失败照片") { store.showExportFailures = true }
                    .font(.caption).buttonStyle(.link).disabled(store.controlsBlocked)
                    .accessibilityIdentifier("export-failed-details")
            }
        }.padding(.horizontal, 14).frame(height: 34).background(Color(white: 0.12))
    }
}

private struct WelcomeView: View {
    @Bindable var store: WorkspaceStore

    /// 首页只讲一件事：这是一款「对话式修图」软件。三块内容是它的三条路，
    /// 不是三个并列的功能——所以标题给对话式修图，预设和 AI 改图跟在下面当说明。
    private struct Path: Identifiable {
        let id: String, icon: String, tint: Color, title: String, text: String, tag: String
    }

    private let paths = [
        Path(id: "chat", icon: "text.bubble.fill", tint: Color(red: 0.46, green: 0.70, blue: 1.0),
             title: "对话式修图",
             text: "说一句「画面暖一点，人脸亮一点」，AI 看完照片给出调色方案。参数能接着改，能对比，也能一键撤销。",
             tag: "需要配置支持看图的 AI 服务"),
        Path(id: "preset", icon: "circle.lefthalf.filled", tint: Color(red: 0.96, green: 0.77, blue: 0.45),
             title: "专业风格与调整",
             text: "内置 70 款风格、外部 .cube LUT、曲线/HSL/色轮与自适应人像精修，全题材适用，本机极速渲染。",
             tag: "70 款风格 · .cube LUT · 全题材自适应"),
        Path(id: "ai", icon: "sparkles", tint: Color(red: 0.75, green: 0.62, blue: 1.0),
             title: "AI 改图与分层",
             text: "支持即梦原生点选标记、Gemini Nano Banana 3 与本机免费分层移动。结果存成新版本，原图永不覆盖。",
             tag: "即梦标记 · 分层画布 · 照片直播"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 78, height: 78)
                .shadow(color: .black.opacity(0.35), radius: 16, y: 5)
            VStack(spacing: 8) {
                Text(AppIdentity.name).font(.system(size: 36, weight: .semibold)).padding(.top, 20)
                Text("对话式修图").font(.system(size: 17)).foregroundStyle(Color.white.opacity(0.6))
            }
            Button("导入照片或文件夹") { store.chooseImport() }
                .buttonStyle(GlassPrimaryButtonStyle(tint: Color(red: 0.22, green: 0.54, blue: 0.96)))
                .disabled(store.importing)
                .padding(.top, 28)
            HStack(alignment: .top, spacing: 18) {
                ForEach(paths) { card($0) }
            }.padding(.top, 46)
            Spacer(minLength: 20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(alignment: .top) {
                RadialGradient(colors: [Color(red: 0.42, green: 0.38, blue: 0.72).opacity(0.22), .clear],
                               center: .init(x: 0.5, y: -0.15), startRadius: 20, endRadius: 520)
            }
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in store.importURLs(urls); return true }
    }

    private func card(_ path: Path) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: path.icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(path.tint).frame(width: 30, height: 30)
                    .background(path.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                Text(path.title).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
            }
            Text(path.text).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.7))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(path.tag).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.42)).lineLimit(1)
        }
        .padding(17)
        .frame(width: 262, height: 176, alignment: .topLeading)
        .appleGlassCard(cornerRadius: 16)
    }
}

struct ComparisonGrid: View {
    @Bindable var store: WorkspaceStore
    var body: some View {
        VStack(spacing: 0) {
            if store.selectedIDs.count > 1 {
                HStack(spacing: 10) {
                    Text("已选 \(store.selectedIDs.count) 张照片")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Button("全选当前") {
                        store.selectedIDs = Set(store.visiblePhotos.map(\.id))
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(ToolAccent.blue.text)
                    Button("取消多选") {
                        if let id = store.currentID { store.selectedIDs = [id] }
                        else { store.selectedIDs = [] }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.76))
                    Button {
                        store.requestRemoveSelectedPhotos()
                    } label: {
                        Label("移除所选", systemImage: "trash")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.52))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.controlsBlocked || store.chatting)
                    .help("从当前图集移除所选照片（保留原文件，⌘⌫）")
                    Spacer()
                    Text("点击左上角圆圈，或按 ⌘ / ⇧ 点击均可多选")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Color(white: 0.14))
                Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 18) {
                    ForEach(store.visiblePhotos) { photo in
                        GridPhotoCard(store: store, photo: photo)
                    }
                }.padding(20)
            }
        }
        .background(Color(white: 0.18))
    }
}

private struct GridPhotoCard: View {
    @Bindable var store: WorkspaceStore
    let photo: PhotoRecord
    @State private var hovering = false

    private var isSelected: Bool { store.selectedIDs.contains(photo.id) }
    private var isCurrent: Bool { photo.id == store.currentID }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if photo.isMissing { MissingPhotoView(name: photo.imported.name, compact: true) }
                else { LocalPhoto(path: store.showOriginal ? photo.imported.original : photo.previewPath ?? photo.imported.original) }
            }
            .frame(height: 176).frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if !photo.ready && !photo.isMissing { ProgressView().controlSize(.mini).padding(8) }
                else { PhotoMarkBadge(photo: photo).padding(6) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !photo.isMissing { PhotoEditBadge(photo: photo).padding(6) }
            }
            .overlay(alignment: .topLeading) {
                // 悬停或已选中时显示左上角多选圆圈，直接点击即可勾选/取消多选，无需记快捷键。
                if hovering || store.selectedIDs.count > 1 || isSelected {
                    Button {
                        store.selectPhoto(photo.id, modifiers: .command)
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.85),
                                             isSelected ? ToolAccent.blue.border : Color.black.opacity(0.45))
                            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                            .padding(7)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(isSelected ? "取消选中此照片" : "加入多选")
                }
            }
            HStack {
                Text(photo.imported.name).lineLimit(1)
                Spacer()
                Text(store.showOriginal ? "原图" : photo.lookName).foregroundStyle(.secondary).lineLimit(1)
            }.font(.caption)
        }
        .padding(8)
        .background(isSelected ? ToolAccent.blue.border.opacity(0.22) : (isCurrent ? Color(white: 0.25) : Color(white: 0.16)))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(isSelected ? ToolAccent.blue.border.opacity(0.85) : (isCurrent ? Color(white: 0.6) : .clear),
                        lineWidth: isSelected ? 1.5 : 1)
        )
        .opacity(photo.excluded ? 0.35 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            let event = NSApp.currentEvent
            let mods = event?.modifierFlags ?? NSEvent.modifierFlags
            if event?.clickCount == 2 && !mods.contains(.command) && !mods.contains(.shift) {
                store.activate(photo.id)
                store.grid = false
            } else {
                store.selectPhoto(photo.id, modifiers: mods)
            }
        }
        .contextMenu { PhotoMarkMenu(store: store, photo: photo) }
        .accessibilityElement(children: .combine).accessibilityLabel("预览 " + photo.imported.name)
    }
}


struct MissingPhotoView: View {
    let name: String
    var compact = false
    var body: some View {
        VStack(spacing: compact ? 6 : 12) {
            Image(systemName: "photo.badge.exclamationmark").font(compact ? .title2 : .largeTitle)
            Text("原图不在原位置").font(compact ? .caption : .headline)
            if !compact { Text(name).font(.callout).lineLimit(2)
                Text("将照片放回原位置后，重新打开图集即可恢复。 ").font(.callout) }
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.15))
    }
}

/// 全站统一的高对比度破坏性操作确认弹窗（移除图集、移除单张/多张、清空对话、清空历史、复原原图、移除模型共用）。
struct ConfirmActionDialog: View {
    let icon: String
    let title: String
    let message: String
    let confirmTitle: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color(red: 0.72, green: 0.19, blue: 0.19), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(message)
                .font(.callout)
                .foregroundStyle(Color.white.opacity(0.80))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("取消", action: cancel)
                    .buttonStyle(MatteActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button(action: confirm) {
                    Text(confirmTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 32)
                        .background(Color(red: 0.82, green: 0.21, blue: 0.21), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 416)
        .background(Color(white: 0.155))
        .preferredColorScheme(.dark)
    }
}

private struct RemovalConfirmDialog: View {
    let pending: PendingRemovalConfirmation
    let cancel: () -> Void
    let confirm: () -> Void

    private var iconName: String {
        switch pending {
        case .album, .photos: return "trash"
        case .clearChat: return "eraser"
        case .clearHistory: return "clock.arrow.circlepath"
        case .resetOriginal: return "arrow.counterclockwise"
        }
    }

    private var titleText: String {
        switch pending {
        case .album(let album):
            return "把图集「\(album.title)」从列表里移除？"
        case .photos(let ids, _, let albumTitle, let emptiesAlbum):
            if emptiesAlbum {
                return ids.count == 1
                    ? "移除最后 1 张照片并移出图集「\(albumTitle)」？"
                    : "移除全部 \(ids.count) 张照片并移出图集「\(albumTitle)」？"
            }
            return ids.count == 1 ? "从图集移除这张照片？" : "从图集移除所选的 \(ids.count) 张照片？"
        case .clearChat:
            return "清空当前图集的对话记录？"
        case .clearHistory:
            return "清空调整历史记录？"
        case .resetOriginal(let count):
            return count > 1 ? "把所选的 \(count) 张照片复原成原图？" : "把这张照片复原成原图？"
        }
    }

    private var detailText: String {
        switch pending {
        case .album(let album):
            return "共 \(album.photos.count) 张照片。只会去掉这条图集记录和它的调整，磁盘上的照片原文件不会被删除。移除后可用 ⌘Z 撤销。"
        case .photos(let ids, let names, let albumTitle, let emptiesAlbum):
            if emptiesAlbum {
                return "移除后「\(albumTitle)」将不再包含照片，会一并从左侧图集列表移出。磁盘上的照片原文件不会被删除，移除后可用 ⌘Z 撤销。"
            }
            if ids.count == 1, let first = names.first {
                return "只会把「\(first)」从「\(albumTitle)」列表里移出，磁盘上的照片原文件不会被删除。移除后可用 ⌘Z 撤销。"
            }
            return "只会把这 \(ids.count) 张照片从「\(albumTitle)」列表里移出，磁盘上的照片原文件不会被删除。移除后可用 ⌘Z 撤销。"
        case .clearChat:
            return "只会清空文字对话记录，不会撤销已经应用到照片上的调色或生成版本。"
        case .clearHistory:
            return "当前照片的画面效果不会改变，但清除后的历史时间线无法找回。"
        case .resetOriginal:
            return "会去掉调色、移除杂物、AI 生成的版本和画质设置，换回导入时的原图。复原后可以用 ⌘Z 撤销找回。"
        }
    }

    private var confirmTitle: String {
        switch pending {
        case .album:
            return "移除图集"
        case .photos(let ids, _, _, let emptiesAlbum):
            if emptiesAlbum { return "移除并移出图集" }
            return ids.count > 1 ? "移除 \(ids.count) 张" : "移除照片"
        case .clearChat:
            return "清空对话"
        case .clearHistory:
            return "清空记录"
        case .resetOriginal:
            return "复原原图"
        }
    }

    var body: some View {
        ConfirmActionDialog(
            icon: iconName,
            title: titleText,
            message: detailText,
            confirmTitle: confirmTitle,
            cancel: cancel,
            confirm: confirm
        )
    }
}
