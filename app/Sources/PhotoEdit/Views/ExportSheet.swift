import SwiftUI

struct ExportFailureSheet: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let report = store.exportFailureReport {
            VStack(alignment: .leading, spacing: 14) {
                Text("导出失败 \(report.issues.count) 张").font(.title2.weight(.semibold))
                Text(report.directory).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(report.directory)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(report.issues) { issue in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(issue.failure.name).font(.callout.weight(.semibold))
                                Text(issue.failure.error).font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.textSelection(.enabled)
                }.frame(minHeight: 70, maxHeight: 260)
                HStack {
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("重试失败照片") { Task { await store.retryFailedExport() } }
                        .buttonStyle(.borderedProminent).disabled(store.controlsBlocked)
                        .accessibilityIdentifier("export-retry-failed")
                }
            }.padding(22).frame(width: 500)
        }
    }
}

/// 极简三步单栏导出（Apple Pixelmator Pro 思路）：
/// 1) 顶部 4 场景一键卡；2) 中间核心 3 项（格式品质 / 尺寸 / 保存与命名）一屏直达；3) 底部专业选项默认折叠。
struct ExportSheet: View {
    @Bindable var store: WorkspaceStore
    @State private var naming = false
    @State private var newPresetName = ""
    @State private var showAdvanced = false
    @State private var customSizeMode = false
    @Environment(\.dismiss) private var dismiss

    private var options: Binding<ExportOptions> { $store.exportOptions }
    private var format: String { store.exportOptions.format ?? "jpeg" }
    private var isJPEG: Bool { format == "jpeg" }
    private var isUserPreset: Bool { store.exportPresets.contains { $0.id == store.selectedExportPreset } }

    private enum Scenario: String, CaseIterable, Identifiable {
        case social, delivery, photoshop, archive
        var id: String { rawValue }
        var title: String {
            switch self {
            case .social: "社交分享"
            case .delivery: "全尺寸交付"
            case .photoshop: "进 PS 精修"
            case .archive: "专业归档"
            }
        }
        var subtitle: String {
            switch self {
            case .social: "JPEG · 2560px"
            case .delivery: "JPEG 96% · 原尺寸"
            case .photoshop: "PSD 分层文件"
            case .archive: "PNG 无损画质"
            }
        }
        var icon: String {
            switch self {
            case .social: "paperplane.fill"
            case .delivery: "photo.fill"
            case .photoshop: "square.3.layers.3d"
            case .archive: "archivebox.fill"
            }
        }
    }

    private var matchedScenario: Scenario? {
        if format == "psd" { return .photoshop }
        if format == "png" { return .archive }
        if isJPEG && store.exportOptions.longEdge == 2560 { return .social }
        if isJPEG && store.exportOptions.longEdge == 0 { return .delivery }
        return nil
    }

    private func applyScenario(_ s: Scenario) {
        customSizeMode = false
        switch s {
        case .social:
            store.exportOptions.format = "jpeg"
            store.exportOptions.quality = 90
            store.exportOptions.longEdge = 2560
            store.exportOptions.sharpen = "screen"
        case .delivery:
            store.exportOptions.format = "jpeg"
            store.exportOptions.quality = 96
            store.exportOptions.longEdge = 0
            store.exportOptions.sharpen = "none"
        case .photoshop:
            store.exportOptions.format = "psd"
            store.exportOptions.longEdge = 0
        case .archive:
            store.exportOptions.format = "png"
            store.exportOptions.longEdge = 0
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部概览头 + 右上角预设管理菜单
            HStack(spacing: 13) {
                if let first = store.targets.first {
                    LocalPhoto(path: first.previewPath ?? first.imported.thumbnail, fill: true)
                        .frame(width: 58, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.14), lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("导出 \(store.targets.count) 张照片")
                        .font(.system(size: 17, weight: .semibold))
                    Text("\(formatSummary) · \(sizeSummary) · \(sampleName)")
                        .font(.caption)
                        .foregroundStyle(Color(white: 0.62))
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                presetMenu
            }
            .padding(.horizontal, 22).padding(.vertical, 15)
            .background(Color(white: 0.125))
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 第 1 步：交付场景 4 选 1
                    VStack(alignment: .leading, spacing: 8) {
                        Text("交付场景").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(white: 0.62))
                        HStack(spacing: 8) {
                            ForEach(Scenario.allCases) { item in
                                let active = matchedScenario == item
                                Button { applyScenario(item) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(active ? Color.white : ToolAccent.blue.text)
                                        Text(item.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(active ? Color.white : Color.white.opacity(0.90))
                                        Text(item.subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(active ? Color.white.opacity(0.82) : Color(white: 0.56))
                                            .lineLimit(1)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.175)),
                                                in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? ToolAccent.blue.border.opacity(0.8) : Color.white.opacity(0.07), lineWidth: 1))
                                    .contentShape(RoundedRectangle(cornerRadius: 9))
                                }.buttonStyle(.plain)
                            }
                        }
                    }

                    // 第 2 步：核心 3 项（格式品质 / 尺寸 / 保存与命名）一屏直达
                    card {
                        VStack(alignment: .leading, spacing: 14) {
                            // 格式
                            VStack(alignment: .leading, spacing: 8) {
                                Text("文件格式").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.88))
                                SegmentedChoice(options: [
                                    .init(value: "jpeg", title: "JPEG"),
                                    .init(value: "png", title: "PNG"),
                                    .init(value: "psd", title: "PSD 分层"),
                                    .init(value: "raw_xmp", title: "RAW + XMP")
                                ], selection: Binding(get: { store.exportOptions.format ?? "jpeg" }, set: { store.exportOptions.format = $0 }), height: 34)

                                if isJPEG {
                                    HStack(spacing: 10) {
                                        Text("画质").font(.callout).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                                        ProSliderTrack(value: Binding(
                                            get: { Double(store.exportOptions.quality) },
                                            set: { store.exportOptions.quality = Int(round($0)) }
                                        ), range: 40...100, title: "品质", reset: 94, onEnd: {})
                                        Text("\(store.exportOptions.quality)%")
                                            .font(.callout.monospacedDigit()).foregroundStyle(Color.white.opacity(0.85))
                                            .frame(width: 42, alignment: .trailing)
                                    }.padding(.top, 2)
                                } else if format == "psd" {
                                    HStack(spacing: 10) {
                                        Text("色深").font(.callout).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                                        SegmentedChoice(options: [
                                            .init(value: 8, title: "8 位 / 通道"),
                                            .init(value: 16, title: "16 位 / 通道")
                                        ], selection: $store.exportOptions.psdDepth, height: 28)
                                            .frame(width: 220)
                                            .accessibilityIdentifier("export-psd-depth")
                                        Spacer()
                                        Text("含原图/修补/AI/调色层").font(.caption).foregroundStyle(.secondary)
                                    }.padding(.top, 2)
                                } else if format == "raw_xmp" {
                                    Text("拷贝原始 RAW 并生成同名 XMP，保存全局调色、曲线、锐化与构图。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }

                            Divider().opacity(0.35)

                            // 图像尺寸
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("图像尺寸").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.88))
                                    Spacer()
                                    if store.exportOptions.longEdge > 0 {
                                        Text("只缩小不放大").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                HStack(spacing: 8) {
                                    sizePill("原尺寸", active: !customSizeMode && store.exportOptions.longEdge == 0) {
                                        customSizeMode = false; store.exportOptions.longEdge = 0
                                    }
                                    sizePill("长边 2560px", active: !customSizeMode && store.exportOptions.longEdge == 2560) {
                                        customSizeMode = false; store.exportOptions.longEdge = 2560
                                    }
                                    sizePill("自定义", active: customSizeMode || (store.exportOptions.longEdge > 0 && store.exportOptions.longEdge != 2560)) {
                                        customSizeMode = true
                                        if store.exportOptions.longEdge == 0 { store.exportOptions.longEdge = 2048 }
                                    }
                                    if customSizeMode || (store.exportOptions.longEdge > 0 && store.exportOptions.longEdge != 2560) {
                                        TextField("像素", value: Binding(
                                            get: { store.exportOptions.longEdge },
                                            set: { store.exportOptions.longEdge = min(max($0, 1), 20000) }
                                        ), format: .number.grouping(.never))
                                        .textFieldStyle(.roundedBorder).frame(width: 82)
                                        Text("px").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }

                            Divider().opacity(0.35)

                            // 保存位置与命名
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    Text("保存到").font(.callout).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                                    Text(store.exportFolder)
                                        .font(.callout).foregroundStyle(Color.white.opacity(0.90))
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 6)
                                    Button("更改…") { store.chooseExportFolder() }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                                HStack(spacing: 10) {
                                    Text("文件名").font(.callout).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                                    let customRename = Binding<Bool>(
                                        get: { store.exportOptions.rename != nil },
                                        set: { store.exportOptions.rename = $0 ? ExportRename(text: "照片") : nil }
                                    )
                                    SegmentedChoice(options: [
                                        .init(value: false, title: "保留原文件名"),
                                        .init(value: true, title: "自定义名称+序号")
                                    ], selection: customRename, height: 28).frame(width: 248)
                                    Spacer(minLength: 0)
                                }
                                if store.exportOptions.rename != nil {
                                    HStack(spacing: 8) {
                                        Spacer().frame(width: 56)
                                        TextField("前缀名称", text: Binding(
                                            get: { store.exportOptions.rename?.text ?? "" },
                                            set: { store.exportOptions.rename?.text = $0 }
                                        )).textFieldStyle(.roundedBorder).frame(width: 180)
                                        Text("起始编号").font(.caption).foregroundStyle(.secondary)
                                        TextField("1", value: Binding(
                                            get: { store.exportOptions.rename?.start ?? 1 },
                                            set: { store.exportOptions.rename?.start = max($0, 0) }
                                        ), format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 68)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }

                    // 第 3 步：更多专业选项（默认收起，点整行展开）
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { showAdvanced.toggle() }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(white: 0.58))
                                    .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                                Text("更多专业选项").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white.opacity(0.88))
                                Spacer()
                                Text(advancedSummary)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.horizontal, 14).frame(height: 40)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)

                        if showAdvanced {
                            Divider().opacity(0.35)
                            VStack(alignment: .leading, spacing: 12) {
                                advRow("子文件夹") {
                                    TextField("留空时，多张会自动新建带时间的文件夹", text: Binding(
                                        get: { store.exportOptions.subfolder ?? "" },
                                        set: { store.exportOptions.subfolder = $0.isEmpty ? nil : $0 }
                                    )).textFieldStyle(.roundedBorder)
                                }
                                advRow("同名文件") {
                                    Picker("现有文件", selection: options.onConflict) {
                                        Text("自动改名").tag("rename")
                                        Text("跳过").tag("skip")
                                    }.labelsHidden().fixedSize()
                                }
                                if isJPEG {
                                    advRow("体积上限") {
                                        Toggle("限制为", isOn: Binding(
                                            get: { store.exportOptions.maxFileKb != nil },
                                            set: { store.exportOptions.maxFileKb = $0 ? 1024 : nil }
                                        )).toggleStyle(.checkbox)
                                        if store.exportOptions.maxFileKb != nil {
                                            TextField("KB", value: Binding(
                                                get: { store.exportOptions.maxFileKb ?? 1024 },
                                                set: { store.exportOptions.maxFileKb = min(max($0, 50), 200000) }
                                            ), format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 76)
                                            Text("KB 以内").foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                advRow("输出锐化") {
                                    SegmentedChoice(options: [
                                        .init(value: "none", title: "不锐化"),
                                        .init(value: "screen", title: "屏幕"),
                                        .init(value: "print", title: "打印")
                                    ], selection: options.sharpen, height: 28).frame(width: 210)
                                }
                                advRow("元数据") {
                                    Toggle("保留相机、镜头与拍摄时间（EXIF）", isOn: options.metadata).toggleStyle(.checkbox)
                                }
                                if format != "raw_xmp" {
                                    advRow("导出 LUT") {
                                        Toggle("同时导出三维 LUT（.cube）", isOn: options.lut)
                                            .toggleStyle(.checkbox).accessibilityIdentifier("export-cube")
                                    }
                                }
                                Divider().opacity(0.3)
                                advRow("添加水印") {
                                    let wmOn = Binding<Bool>(
                                        get: { store.exportOptions.watermark != nil },
                                        set: { store.exportOptions.watermark = $0 ? ExportWatermark() : nil }
                                    )
                                    Toggle("启用文字或图片水印", isOn: wmOn).toggleStyle(.checkbox)
                                }
                                if store.exportOptions.watermark != nil {
                                    advRow("水印文字") {
                                        TextField("水印文字", text: Binding(
                                            get: { store.exportOptions.watermark?.text ?? "" },
                                            set: { store.exportOptions.watermark?.text = $0 }
                                        )).textFieldStyle(.roundedBorder)
                                    }
                                    advRow("水印图片") {
                                        if let logo = store.exportOptions.watermark?.logo {
                                            Text((logo as NSString).lastPathComponent).lineLimit(1).foregroundStyle(.secondary)
                                            Button("移除") { store.exportOptions.watermark?.logo = nil }.controlSize(.small)
                                        }
                                        Button("选择…") { chooseLogo() }.controlSize(.small)
                                    }
                                    advRow("位置") {
                                        Picker("位置", selection: Binding(
                                            get: { store.exportOptions.watermark?.position ?? "bottom_right" },
                                            set: { store.exportOptions.watermark?.position = $0 }
                                        )) {
                                            ForEach(Self.positions, id: \.0) { Text($0.1).tag($0.0) }
                                        }.labelsHidden().fixedSize()
                                    }
                                    advRow("大小") {
                                        ProSliderTrack(value: Binding(
                                            get: { store.exportOptions.watermark?.size ?? 0.04 },
                                            set: { store.exportOptions.watermark?.size = $0 }
                                        ), range: 0.015...0.15, title: "水印大小", reset: 0.04, onEnd: {})
                                    }
                                    advRow("不透明度") {
                                        ProSliderTrack(value: Binding(
                                            get: { store.exportOptions.watermark?.opacity ?? 0.6 },
                                            set: { store.exportOptions.watermark?.opacity = $0 }
                                        ), range: 0.1...1, title: "不透明度", reset: 0.6, onEnd: {})
                                        Text("\(Int((store.exportOptions.watermark?.opacity ?? 0.6) * 100))%")
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                                    }
                                }
                                advRow("出片信息条") {
                                    Toggle("在照片底部添加机型与拍摄参数边框", isOn: options.infoBar).toggleStyle(.checkbox)
                                }
                                if store.exportOptions.infoBar {
                                    advRow("拍摄地点") {
                                        TextField("可选地点", text: options.place).textFieldStyle(.roundedBorder)
                                    }
                                }
                            }.padding(14)
                        }
                    }
                    .background(Color(white: 0.175), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
            }
            .background(Color(white: 0.145))

            Divider()
            HStack(spacing: 10) {
                Text("导出至：\(Self.folderTitle(store.exportFolder))")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("导出 \(store.targets.count) 张") { store.export() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(!canExport)
            }.padding(.horizontal, 22).padding(.vertical, 13).background(Color(white: 0.125))
        }
        .frame(width: 600, height: 600)
        .focusable(false)
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
        .alert("存为导出预设", isPresented: $naming) {
            TextField("预设名称", text: $newPresetName)
            Button("存储") { store.addExportPreset(named: newPresetName); newPresetName = "" }
            Button("取消", role: .cancel) { newPresetName = "" }
        }
    }

    private var presetMenu: some View {
        Menu {
            Section("内置预设") {
                ForEach(ExportPreset.builtins) { preset in
                    Button(preset.name) { store.selectExportPreset(preset) }
                }
            }
            if !store.exportPresets.isEmpty {
                Section("我的预设") {
                    ForEach(store.exportPresets) { preset in
                        Button(preset.name) { store.selectExportPreset(preset) }
                    }
                }
            }
            Divider()
            Button("存为新预设…") { naming = true }
            if isUserPreset {
                Button("删除当前预设", role: .destructive) { store.removeSelectedExportPreset() }
            }
            Divider()
            Button("导入预设文件…") { store.importExportPreset() }
            Button("导出当前预设…") { store.exportExportPreset() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.below.rectangle").font(.system(size: 11.5))
                Text("预设").font(.system(size: 12.5, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.10), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .background(Color(white: 0.175), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))
    }

    private func sizePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color(white: 0.78))
                .padding(.horizontal, 11).frame(height: 28)
                .background(active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.22)),
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(active ? ToolAccent.blue.border.opacity(0.8) : Color.white.opacity(0.08), lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func advRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
            content()
            Spacer(minLength: 0)
        }
    }

    private var canExport: Bool {
        let o = store.exportOptions
        if let rename = o.rename, rename.text.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if let mark = o.watermark, mark.text.trimmingCharacters(in: .whitespaces).isEmpty, mark.logo == nil { return false }
        if let subfolder = o.subfolder, subfolder.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        return !store.targets.isEmpty
    }

    private var formatSummary: String {
        if isJPEG { return "JPEG \(store.exportOptions.quality)%" }
        if format == "psd" { return "PSD \(store.exportOptions.psdDepth)位" }
        if format == "raw_xmp" { return "RAW + XMP" }
        return "PNG 无损"
    }

    private var sizeSummary: String {
        store.exportOptions.longEdge > 0 ? "长边 \(store.exportOptions.longEdge)px" : "原尺寸"
    }

    private var advancedSummary: String {
        var tags: [String] = []
        if store.exportOptions.watermark != nil { tags.append("水印") }
        if store.exportOptions.infoBar { tags.append("信息条") }
        if store.exportOptions.lut { tags.append(".cube LUT") }
        if store.exportOptions.sharpen != "none" { tags.append("锐化") }
        if tags.isEmpty { return "锐化、水印、元数据、LUT" }
        return "已启用：" + tags.joined(separator: " · ")
    }

    private static func folderTitle(_ path: String) -> String {
        path == FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ? "桌面" : (path as NSString).lastPathComponent
    }

    private var sampleName: String {
        let suffix = isJPEG ? ".jpg" : format == "psd" ? ".psd" : format == "raw_xmp" ? "（原扩展名）" : ".png"
        if let rename = store.exportOptions.rename { return "\(rename.text)-\(String(format: "%04d", rename.start))\(suffix)" }
        return ((store.targets.first?.imported.name ?? "") as NSString).deletingPathExtension + suffix
    }

    private static let positions = [("bottom_right", "右下"), ("bottom_left", "左下"), ("top_right", "右上"), ("top_left", "左上"), ("center", "居中")]

    private func chooseLogo() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg]
        if panel.runModal() == .OK, let url = panel.url { store.exportOptions.watermark?.logo = url.path }
    }
}
