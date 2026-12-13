import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(store: store)
            Divider()
            HStack(spacing: 0) {
                if store.showLibrary {
                    LibrarySidebar(store: store).frame(width: 216)
                    Divider()
                }
                if store.showPhotoLiveReview {
                    PhotoLiveReviewPanel(store: store)
                } else if store.photos.isEmpty {
                    WelcomeView(store: store)
                } else {
                    HSplitView {
                        VStack(spacing: 0) {
                            CanvasHeader(store: store)
                            if store.grid { ComparisonGrid(store: store) }
                            else if let photo = store.current, photo.isMissing { MissingPhotoView(name: photo.imported.name) }
                            else {
                                PhotoCanvas(store: store)
                                    .overlay {
                                        if ["chat", "adjust"].contains(store.inspectorTab) {
                                            FloatingEditPanel(store: store).id(store.currentID)
                                        }
                                    }
                            }
                            Divider()
                            FilmstripView(store: store).frame(minHeight: 150, idealHeight: 156, maxHeight: 174)
                        }.frame(minWidth: 560)
                        InspectorView(store: store).frame(minWidth: 320, idealWidth: 350, maxWidth: 390)
                            .disabled(store.current?.isMissing == true)
                    }
                }
            }
            Divider()
            WorkspaceStatus(store: store)
        }
        .frame(minWidth: 1180, minHeight: 720)
        .background(Color(white: 0.18))
        .tint(Color(white: 0.8))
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
        .sheet(isPresented: $store.showCull) { CullSheet(store: store).preferredColorScheme(.dark) }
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
}

private struct WorkspaceHeader: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @State private var showingReset = false
    @State private var showingHistory = false
    private var resetTitle: String {
        store.targets.count > 1 ? "把所选的 \(store.targets.count) 张照片复原成原图？" : "把这张照片复原成原图？"
    }
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().interpolation(.high)
                    .frame(width: 34, height: 34)
                Text(AppIdentity.name).font(.system(size: 16, weight: .semibold))
                    .fixedSize()
            }
            .frame(width: 188, alignment: .leading)
            Divider().frame(height: 24)
            HStack(spacing: 14) {
                Button { store.showLibrary.toggle() } label: { Label("图集", systemImage: "sidebar.left") }
                    .help("显示或隐藏图集栏")
                Button { store.chooseImport() } label: { Label("添加照片", systemImage: "plus") }
                    .disabled(store.controlsBlocked)
            }
            Spacer(minLength: 16)
            if !store.photos.isEmpty {
                HStack(spacing: 6) {
                    Button { store.undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                        .help("撤销上一步（⌘Z）").disabled(!store.canUndo || store.undoBlocked)
                    Button { store.redo() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                        .help("重做（⇧⌘Z）").disabled(!store.canRedo || store.redoBlocked)
                    Button { showingHistory.toggle() } label: { Label("历史记录", systemImage: "clock.arrow.circlepath") }
                        .help("查看调整历史")
                        .popover(isPresented: $showingHistory, arrowEdge: .bottom) {
                            HistoryPanel(store: store).frame(width: 260, height: 350)
                        }
                    Button { showingReset = true } label: { Label("复原", systemImage: "arrow.counterclockwise") }
                        .help("把照片恢复成导入时的原图").disabled(store.targets.isEmpty || store.controlsBlocked)
                }.labelStyle(.titleAndIcon)
                    .alert(resetTitle, isPresented: $showingReset) {
                        Button("复原原图") { store.resetToOriginal() }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("会去掉调色、移除杂物、AI 生成的版本和画质设置，换回导入时的原图。复原后可以用「撤销」找回。")
                    }
                Divider().frame(height: 22)
                Button("导出 \(store.targets.count) 张…") { store.showExportOptions = true }
                    .buttonStyle(.borderedProminent).disabled(store.targets.isEmpty || store.controlsBlocked)
            }
        }.padding(.leading, 14).padding(.trailing, 20).frame(height: 64).background(Color(white: 0.13))
        .buttonStyle(.borderless)
    }
}

private struct CanvasHeader: View {
    @Bindable var store: WorkspaceStore
    @ViewBuilder private func toolButtons(spacing: CGFloat, group: Int = 0) -> some View {
        HStack(spacing: spacing) {
            if group != 2 {
            chip("原图", "circle.lefthalf.filled", store.showOriginal, help: "按 \\ 切换整张原图") { store.toggleOriginal() }
            chip("对比", "rectangle.split.2x1", store.splitCompare && !store.grid,
                 help: store.compareAvailable ? "拖动画面上的分隔线比较原图和调整后" : "请先完成当前工具，再查看对比") { store.toggleCompare() }
                .disabled(!store.compareAvailable)
            Divider().frame(height: 18)
            chip("裁切", "crop.rotate", store.inspectorTab == "crop", help: "裁切、旋转与翻转") { pick("crop") }
                .disabled(store.controlsBlocked)
            }
            if group != 1 {
            chip("移除", "bandage", store.inspectorTab == "repair", help: "移除杂物") { pick("repair") }
                .disabled(store.controlsBlocked && store.inspectorTab != "repair")
            chip("抠图", "scissors", store.inspectorTab == "cutout", help: "抠出照片中的主体，另存透明 PNG") { pick("cutout") }
                .disabled(store.controlsBlocked)
            chip("画质", "wand.and.stars", store.inspectorTab == "quality", help: "降噪与放大") { pick("quality") }
                .disabled(store.controlsBlocked)
            }
        }.fixedSize().disabled(store.current?.isMissing == true)
    }

    /// 工具按钮：选中的那个整块高亮成浅色胶囊，一眼能看出现在在哪一页。
    private func chip(_ title: String, _ icon: String, _ isOn: Bool, help: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.callout.weight(isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Color(white: 0.12) : Color.white.opacity(0.82))
            .padding(.horizontal, 10).frame(height: 26)
            .background(isOn ? Color.white.opacity(0.92) : Color.clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func pick(_ name: String) {
        if store.floatingEditOpen { store.closeFloatingEdit() }
        store.inspectorTab = store.inspectorTab == name ? store.lastMainTab : name
    }

    var body: some View {
        // 工具按钮始终带文字；窗口窄时先藏照片名，再把按钮间距收紧，不退化成看不懂的纯图标。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { title; Spacer(minLength: 12); toolButtons(spacing: 8); Divider().frame(height: 18); gridPicker }.frame(height: 54)
            HStack(spacing: 10) { Spacer(minLength: 0); toolButtons(spacing: 6); Divider().frame(height: 18); gridPicker }.frame(height: 54)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) { toolButtons(spacing: 4, group: 1); Spacer(minLength: 0); gridPicker }
                HStack(spacing: 4) { toolButtons(spacing: 4, group: 2); Spacer(minLength: 0) }
            }.padding(.vertical, 8)
        }.padding(.horizontal, 18)
    }

    @ViewBuilder private var title: some View {
        HStack(spacing: 8) {
            Text(store.grid ? "整批预览" : store.current?.imported.name ?? "").font(.callout.weight(.medium)).lineLimit(1)
            if !store.grid, let photo = store.current { Text(photo.lookName).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }.fixedSize()
    }

    private var gridPicker: some View {
        Picker("预览方式", selection: $store.grid) {
            Image(systemName: "rectangle").tag(false)
            Image(systemName: "square.grid.2x2").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 72).disabled(store.inspectorTab == "repair")
            .onChange(of: store.grid) { _, value in if value { store.closeFloatingEdit(); store.refreshGrid() } }
            .help("单张／整批预览")
    }
}

private struct WorkspaceStatus: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var updates: UpdateChecker
    var body: some View {
        HStack(spacing: 10) {
            Button { AboutState.shared.tab = .intro; openWindow(id: "about") } label: {
                Label("关于", systemImage: "info.circle")
                    .font(.callout.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(white: 0.23), in: RoundedRectangle(cornerRadius: 7))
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
        }.padding(.horizontal, 16).frame(height: 44).background(Color(white: 0.12))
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
             title: "预设调色",
             text: "常规与风格化两组共 34 款，一键套上，再拉强度、光线和颜色。这些在本机算，不用 AI 账号。",
             tag: "常规 · 风格化"),
        Path(id: "ai", icon: "sparkles", tint: Color(red: 0.75, green: 0.62, blue: 1.0),
             title: "AI 改图",
             text: "换背景、加东西、只改一块选区，按你的要求重新画一版。结果存成新版本，原图不动。",
             tag: "需要配置出图服务"),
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
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 3)
                .disabled(store.importing)
                .padding(.top, 30)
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
        .background(Color(white: 0.215), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.07), lineWidth: 1))
    }
}

struct ComparisonGrid: View {
    @Bindable var store: WorkspaceStore
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 18) {
                ForEach(store.visiblePhotos) { photo in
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
                                if store.selectedIDs.count > 1 && store.selectedIDs.contains(photo.id) {
                                    Image(systemName: "checkmark.circle.fill").font(.callout)
                                        .foregroundStyle(.white, ToolAccent.blue.border).padding(6)
                                }
                            }
                        HStack {
                            Text(photo.imported.name).lineLimit(1)
                            Spacer()
                            Text(store.showOriginal ? "原图" : photo.lookName).foregroundStyle(.secondary).lineLimit(1)
                        }.font(.caption)
                    }.padding(8)
                        .background(photo.id == store.currentID ? Color(white: 0.25) : Color(white: 0.16))
                        .overlay(Rectangle().stroke(photo.id == store.currentID ? Color(white: 0.6) : .clear, lineWidth: 1))
                        .opacity(photo.excluded ? 0.35 : 1)
                        .onTapGesture(count: 2) { store.activate(photo.id); store.grid = false }
                        .onTapGesture { store.selectPhoto(photo.id, modifiers: NSEvent.modifierFlags) }
                        .contextMenu { PhotoMarkMenu(store: store, photo: photo) }
                        .accessibilityElement(children: .combine).accessibilityLabel("预览 " + photo.imported.name)
                }
            }.padding(20)
        }.background(Color(white: 0.18))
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
