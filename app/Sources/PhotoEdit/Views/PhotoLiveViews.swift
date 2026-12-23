import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhotoLiveSheet: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) var dismiss
    @State private var settings = PhotoLiveSettings()
    @State private var selectedScene = PhotoLiveScene.speaker
    @State private var showAdvanced = false
    @State private var fileError: String?

    private var isPailixiang: Bool { settings.platform == .pailixiang }
    private var incomingHasUploadedDir: Bool {
        !settings.incoming.isEmpty && FileManager.default.fileExists(atPath: URL(fileURLWithPath: settings.incoming).appendingPathComponent("已上传").path)
    }
    private var destinationHasUploadedDir: Bool {
        !settings.destination.isEmpty && FileManager.default.fileExists(atPath: URL(fileURLWithPath: settings.destination).appendingPathComponent("已上传").path)
    }
    private var sameFolderConflict: Bool {
        guard !settings.incoming.isEmpty, !settings.destination.isEmpty else { return false }
        let a = URL(fileURLWithPath: settings.incoming).resolvingSymlinksInPath().path
        let b = URL(fileURLWithPath: settings.destination).resolvingSymlinksInPath().path
        return a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }
    private var validationHint: String? {
        if settings.incoming.isEmpty { return isPailixiang ? "请先选择拍立享「修图助手」里的下载目录。" : "请先选择收片文件夹。" }
        if sameFolderConflict { return "收片目录和交付目录不能相同或互相包含，请选择两个独立文件夹。" }
        if !settings.destination.isEmpty && !settings.allowPublish {
            return "已选定交付目录，请勾选「确认写入此目录」后才会自动输出到拍立享上传目录。"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 顶部标题与状态徽标
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(store.photoLiveState.running ? Color.green : ToolAccent.blue.text)
                        Text("照片直播").font(.title2.weight(.semibold))
                        statusBadge
                    }
                    Text(settings.platform.subtitle)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }

            platformSegmentBar

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 第一步：对接目录（图解左右双栏流转）
                    stepCard(step: "1", title: isPailixiang ? "对接拍立享「修图助手」目录" : "选择收片与交付目录") {
                        folderTransferRow
                        if isPailixiang {
                            HStack(spacing: 12) {
                                complianceTag("保留原文件名")
                                complianceTag("sRGB JPG 根目录直出")
                                complianceTag("自动跳过「已上传」")
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 2)
                            Text("提示：请确保本机系统时间与北京时间同步，否则拍立享客户端校验时间戳会拒绝上传。")
                                .font(.caption2).foregroundStyle(Color(white: 0.58))
                        }
                    }

                    // 第二步：处理方式与修图方案
                    stepCard(step: "2", title: "处理方式与修图基准") {
                        modeSelectionRow

                        HStack(spacing: 10) {
                            Button {
                                applyCurrentPhoto(toAllScenes: true)
                            } label: {
                                Label("套用当前照片调色到全部场景", systemImage: "slider.horizontal.3")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(MatteActionStyle())
                            .disabled(store.current == nil || store.photoLiveState.running)
                            Text("已配置 \(settings.recipes.count) / 5 个场景")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("导入方案…", action: loadEvent).buttonStyle(MatteActionStyle())
                                .disabled(store.photoLiveState.running)
                            Button("存为方案…", action: saveEvent).buttonStyle(MatteActionStyle())
                                .disabled(store.photoLiveState.running)
                        }

                        advancedRecipeGroup
                    }

                    // 第三步：运行监控（监听中时显示）
                    if store.photoLiveState.running {
                        liveMonitorCard
                    }
                }
            }
            .frame(maxHeight: 460)

            // 错误或配置提醒
            if let error = fileError ?? store.photoLiveWarning ?? store.photoLiveState.warning {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).font(.callout).foregroundStyle(Color(white: 0.90))
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else if !store.photoLiveState.running, let hint = validationHint {
                Text(hint).font(.caption).foregroundStyle(Color.orange.opacity(0.92))
            }

            // 底部按钮栏
            HStack {
                Text("不会切换或打断你正在编辑的照片")
                    .font(.caption).foregroundStyle(Color(white: 0.52))
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(MatteActionStyle())
                    .keyboardShortcut(.cancelAction)
                if store.photoLiveState.running {
                    Button(store.photoLiveState.paused ? "继续监听" : "暂停监听") {
                        Task { await store.pausePhotoLive() }
                    }
                    Button("停止监听") { Task { await store.stopPhotoLive() } }
                        .buttonStyle(.borderedProminent)
                        .tint(.red.opacity(0.85))
                } else {
                    Button("开始监听") {
                        Task {
                            await store.startPhotoLive(settings)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(settings.incoming.isEmpty || sameFolderConflict || (!settings.destination.isEmpty && !settings.allowPublish) || store.photoLivePending)
                }
            }
        }
        .padding(22)
        .frame(width: 660)
        .onAppear { settings = store.photoLiveSettings }
    }

    private var platformSegmentBar: some View {
        HStack(spacing: 6) {
            ForEach(PhotoLivePlatform.allCases) { item in
                let active = settings.platform == item
                Button {
                    settings.platform = item
                    if item == .pailixiang && settings.mode == .manual {
                        settings.mode = .smart
                    }
                } label: {
                    let fg: Color = active ? .white : Color(white: 0.72)
                    let bg: AnyShapeStyle = active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.clear)
                    let stroke: Color = active ? ToolAccent.blue.border.opacity(0.65) : .clear
                    HStack(spacing: 6) {
                        Image(systemName: item == .pailixiang ? "camera.aperture" : "folder.badge.gearshape")
                            .font(.system(size: 12, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .foregroundStyle(fg)
                    .background(bg, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(stroke, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .disabled(store.photoLiveState.running)
    }

    private var folderTransferRow: some View {
        HStack(alignment: .top, spacing: 10) {
            folderBox(
                badge: "① 收片源",
                title: isPailixiang ? "拍立享下载目录" : "收片文件夹",
                path: settings.incoming,
                placeholder: isPailixiang ? "选拍立享客户端的「下载」目录" : "选择摄影师传图文件夹",
                detectedNote: isPailixiang && incomingHasUploadedDir ? "检测到「已上传」子目录（将自动跳过）" : nil,
                onChoose: { chooseFolder { settings.incoming = $0 } }
            ) {
                Toggle("同时处理目录里已有照片", isOn: $settings.includeExisting)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(white: 0.55))
                .padding(.top, 38)
            folderBox(
                badge: "② 出片目标",
                title: isPailixiang ? "拍立享上传目录" : "交付文件夹（可选）",
                path: settings.destination,
                placeholder: isPailixiang ? "选拍立享客户端的「上传」目录" : "不选则仅生成本地待复核成片",
                detectedNote: isPailixiang && destinationHasUploadedDir ? "已检测到拍立享「已上传」归档目录" : nil,
                onChoose: {
                    chooseFolder {
                        settings.destination = $0
                        settings.allowPublish = false
                    }
                }
            ) {
                if !settings.destination.isEmpty {
                    Toggle(isPailixiang ? "确认写入此目录（将自动回传云端）" : "确认写入此目录", isOn: $settings.allowPublish)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .foregroundStyle(settings.allowPublish ? Color.green : Color.orange)
                } else {
                    Text("未选择时仅保存本地成片")
                        .font(.caption).foregroundStyle(Color(white: 0.50))
                }
            }
        }
        .disabled(store.photoLiveState.running)
    }

    private var modeSelectionRow: some View {
        HStack(spacing: 8) {
            ForEach(PhotoLiveMode.allCases) { mode in
                let active = settings.mode == mode
                Button { settings.mode = mode } label: {
                    let bg: AnyShapeStyle = active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.145))
                    let stroke: Color = active ? ToolAccent.blue.border.opacity(0.75) : Color.white.opacity(0.08)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mode.title)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.white : Color(white: 0.85))
                        Text(mode.detail)
                            .font(.caption2)
                            .foregroundStyle(active ? Color.white.opacity(0.80) : Color(white: 0.56))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(bg, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
        }
        .disabled(store.photoLiveState.running)
    }

    private var advancedRecipeGroup: some View {
        DisclosureGroup("高级场景策略（按发言人 / 舞台 / 观众 / 合影 / 空镜微调）", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("场景", selection: $selectedScene) {
                        ForEach(PhotoLiveScene.allCases) { Text($0.title).tag($0) }
                    }.frame(maxWidth: 200)
                    Button("仅绑定到「\(selectedScene.title)」") {
                        applyCurrentPhoto(toAllScenes: false)
                    }
                    .disabled(store.current == nil)
                    Spacer()
                }
                HStack {
                    Text("保纹理匀肤").frame(width: 72, alignment: .leading)
                    ProSliderTrack(value: Binding(
                        get: { settings.recipes[selectedScene.rawValue]?["portrait_smooth"] ?? 0 },
                        set: { v in
                            var r = settings.recipes[selectedScene.rawValue] ?? [:]
                            r["portrait_smooth"] = (v * 20).rounded() / 20
                            settings.recipes[selectedScene.rawValue] = r
                        }
                    ), range: 0...0.6, title: "保纹理匀肤", reset: 0, onEnd: {})
                    Text("\(Int(((settings.recipes[selectedScene.rawValue]?["portrait_smooth"] ?? 0) * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text("淡化瑕疵").frame(width: 72, alignment: .leading)
                    ProSliderTrack(value: Binding(
                        get: { settings.recipes[selectedScene.rawValue]?["portrait_spots"] ?? 0 },
                        set: { v in
                            var r = settings.recipes[selectedScene.rawValue] ?? [:]
                            r["portrait_spots"] = (v * 20).rounded() / 20
                            settings.recipes[selectedScene.rawValue] = r
                        }
                    ), range: 0...0.6, title: "淡化瑕疵", reset: 0, onEnd: {})
                    Text("\(Int(((settings.recipes[selectedScene.rawValue]?["portrait_spots"] ?? 0) * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
            }
            .font(.callout).padding(.top, 8)
            .disabled(store.photoLiveState.running)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Color(white: 0.78))
    }

    private var liveMonitorCard: some View {
        let counts = store.photoLiveState.counts ?? [:]
        let processing = (counts["running"] ?? 0) + (counts["retry"] ?? 0)
        let review = counts["review"] ?? store.photoLiveReview.count
        let delivered = store.photoLiveLocallyExported
        let failed = store.photoLiveFailedCount
        return stepCard(step: "3", title: "实时监听状态") {
            HStack(spacing: 10) {
                statTile("处理中", value: processing, color: ToolAccent.blue.text)
                statTile("待复核", value: review, color: review > 0 ? Color.orange : Color(white: 0.75))
                statTile("已交付", value: delivered, color: Color.green)
                statTile("失败", value: failed, color: failed > 0 ? Color.red : Color(white: 0.65))
            }
            if review > 0 {
                Button {
                    store.showPhotoLiveReview = true
                    dismiss()
                } label: {
                    Label("进入待复核队列（\(review) 张）", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(MatteActionStyle())
            }
        }
    }

    private var statusBadge: some View {
        let running = store.photoLiveState.running
        let paused = store.photoLiveState.paused
        let text = running ? (paused ? "已暂停" : "监听中") : "未启动"
        let color: Color = running ? (paused ? .orange : .green) : Color(white: 0.58)
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }

    private func stepCard<Content: View>(step: String, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Text(step)
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(ToolAccent.blue.fill, in: Circle())
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Spacer()
            }
            content()
        }
        .padding(14)
        .background(Color(white: 0.165), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func folderBox<Footer: View>(badge: String, title: String, path: String, placeholder: String,
                                         detectedNote: String?, onChoose: @escaping () -> Void,
                                         @ViewBuilder footer: () -> Footer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ToolAccent.blue.text)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(ToolAccent.blue.text.opacity(0.14), in: Capsule())
                Spacer()
                if !path.isEmpty {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    } label: {
                        Image(systemName: "arrow.up.forward.square").font(.caption)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("在访达中打开此目录")
                }
            }
            Text(title).font(.system(size: 12.5, weight: .semibold))
            HStack(spacing: 6) {
                Text(path.isEmpty ? placeholder : URL(fileURLWithPath: path).lastPathComponent)
                    .font(.callout)
                    .foregroundStyle(path.isEmpty ? Color(white: 0.48) : Color.white.opacity(0.92))
                    .lineLimit(1).truncationMode(.middle)
                    .help(path.isEmpty ? placeholder : path)
                Spacer(minLength: 4)
                Button("选择…", action: onChoose).controlSize(.small)
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(Color(white: 0.115), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.08), lineWidth: 1))
            if let note = detectedNote {
                Label(note, systemImage: "checkmark.circle.fill")
                    .font(.caption2).foregroundStyle(.green)
            }
            footer()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.135), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.06), lineWidth: 1))
    }

    private func complianceTag(_ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(.green)
            Text(title).font(.caption2).foregroundStyle(Color(white: 0.78))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color.green.opacity(0.08), in: Capsule())
    }

    private func statTile(_ title: String, value: Int, color: Color) -> some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                .foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 9)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyCurrentPhoto(toAllScenes: Bool) {
        guard let current = store.current else { return }
        let params = current.parameters
        let base: [String: Double] = [
            "exposure": params.exposure, "temperature": params.temperature,
            "tint": params.tint, "highlights": params.highlights,
            "group_face_balance": params.groupFaceBalance,
            "contrast": params.contrast, "saturation": params.saturation,
            "vibrance": params.vibrance, "light": params.light
        ]
        let targets = toAllScenes ? PhotoLiveScene.allCases : [selectedScene]
        for scene in targets {
            settings.recipes[scene.rawValue] = base
        }
        Task {
            struct Sample: Decodable { var skin: [String: Double] }
            if let result: Sample = try? await store.engine.request("photo-live/sample", body: ["id": current.assetID]) {
                for scene in targets where settings.recipes[scene.rawValue] != nil {
                    settings.recipes[scene.rawValue]?.merge(result.skin) { _, newest in newest }
                }
            }
        }
    }

    private func chooseFolder(onChange: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { onChange(url.path) }
    }

    private func loadEvent() {
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "suievent") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            guard file.pathExtension.lowercased() == "suievent" else {
                throw CocoaError(.fileReadUnknown)
            }
            let attributes = try file.resourceValues(forKeys: [.fileSizeKey])
            guard let count = attributes.fileSize, count <= 256 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            let parsed = try JSONDecoder().decode(EventRecipeFile.self, from: Data(contentsOf: file))
            guard parsed.version == 1, parsed.recipes.keys.allSatisfy({ PhotoLiveScene(rawValue: $0) != nil }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            settings.recipes = parsed.recipes
            fileError = nil
        } catch { fileError = "无法打开活动方案，原设置未改。" }
    }

    private func saveEvent() {
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: "suievent") { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = "我的活动.suievent"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let data = try JSONEncoder().encode(EventRecipeFile(recipes: settings.recipes))
            try data.write(to: file, options: .atomic)
            fileError = nil
        } catch { fileError = "活动方案未能保存。" }
    }

    private struct EventRecipeFile: Codable {
        var version = 1
        var recipes: [String: [String: Double]]
    }
}

struct PhotoLiveReviewPanel: View {
    let store: WorkspaceStore
    @State private var selected: String?
    @State private var comparison = 0.5
    @State private var exposure = 0.0
    var body: some View {
        let rows=store.photoLiveReview
        let item=rows.first { $0.id == selected } ?? rows.first
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("待复核 \(rows.count)").font(.headline)
                Spacer()
                Button("回到照片") { store.showPhotoLiveReview=false }.buttonStyle(.plain)
            }
            if let item {
                HStack(spacing: 12) {
                    ScrollView {
                        VStack(alignment: .leading,spacing:4) {
                            ForEach(rows){ row in
                                Button {
                                    selected=row.id
                                    comparison=0.5
                                    exposure=0
                                } label: {
                                    Text(row.name).lineLimit(1).truncationMode(.middle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(5)
                                        .background(row.id==item.id ? Color.white.opacity(0.11):Color.clear,
                                                    in:RoundedRectangle(cornerRadius:4))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(width:155)
                    VStack(spacing: 10) {
                        compare(item).frame(minHeight: 220, maxHeight: .infinity)
                        HStack(spacing: 14) {
                            Button("排除 (X)") { review(item, false) }
                                .keyboardShortcut("x", modifiers: [])
                                .disabled(store.photoLivePending)
                            Spacer(minLength: 8)
                            HStack(spacing: 8) {
                                if let warning = item.delivery ?? (item.flags ?? []).first {
                                    Text(warning)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Divider().frame(height: 14)
                                }
                                Text("曝光微调")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .onTapGesture(count: 2) { exposure = 0 }
                                    .help("双击归零")
                                ProSliderTrack(value: Binding(
                                    get: { exposure },
                                    set: { exposure = ($0 * 20).rounded() / 20 }
                                ), range: -0.5...0.5, title: "曝光微调", reset: 0, onEnd: {})
                                    .frame(width: 130)
                                    .accessibilityLabel("交付前微调曝光")
                                Text(String(format: "%+.2f", exposure))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 38, alignment: .trailing)
                            }
                            Spacer(minLength: 8)
                            Button("通过并导出") { review(item, true) }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut(.defaultAction)
                                .disabled(store.photoLivePending)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08)))
                    }
                }
            } else {
                Spacer()
                Text("暂时没有待复核照片。").foregroundStyle(.secondary)
                Spacer()
            }
        }.padding(14)
        .onChange(of:item?.id) { _,_ in exposure=0; comparison=0.5 }
    }

    @ViewBuilder private func compare(_ item: PhotoLiveRow) -> some View {
        if let after = item.preview.flatMap(NSImage.init(contentsOfFile:)) {
            GeometryReader { g in
                let ratio = max(after.size.width, 1) / max(after.size.height, 1)
                let w = max(1, min(g.size.width - 24, (g.size.height - 16) * ratio))
                let h = w / ratio
                let x = w * comparison
                ZStack {
                    Image(nsImage: after)
                        .resizable()
                        .frame(width: w, height: h)
                        .brightness(exposure * 0.12)
                    if let before = item.source.flatMap(NSImage.init(contentsOfFile:)) {
                        Image(nsImage: before)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                            .clipped()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: x)
                            }
                        Rectangle()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 1.5, height: h)
                            .position(x: x, y: h / 2)
                            .shadow(color: .black.opacity(0.45), radius: 2)
                        Image(systemName: "chevron.left.chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.95), in: Circle())
                            .shadow(color: .black.opacity(0.4), radius: 3)
                            .position(x: x, y: h / 2)
                        HStack {
                            reviewBadge("原片").opacity(comparison > 0.1 ? 1 : 0)
                            Spacer()
                            reviewBadge("自动成片").opacity(comparison < 0.9 ? 1 : 0)
                        }
                        .padding(10)
                        .frame(width: w, height: h, alignment: .bottom)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { value in
                        comparison = min(1, max(0, value.location.x / w))
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Text("成片预览还未就绪").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }

    private func reviewBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 5))
    }

    private func review(_ item: PhotoLiveRow,_ apply: Bool) {
        let value=exposure
        Task { await store.reviewPhotoLive(item.id, approve:apply, exposure:value) }
    }
}
