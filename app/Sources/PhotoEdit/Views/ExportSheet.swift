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

/// 导出：左边预设，右边按用途分组的设置。选预设只是填好右边，右边随时可改。
struct ExportSheet: View {
    @Bindable var store: WorkspaceStore
    @State private var naming = false
    @State private var newPresetName = ""
    @State private var open: Set<String> = ["location", "name", "file"]
    @Environment(\.dismiss) private var dismiss

    private var options: Binding<ExportOptions> { $store.exportOptions }
    private var isJPEG: Bool { store.exportOptions.format == "jpeg" || store.exportOptions.format == nil }
    private var isUserPreset: Bool { store.exportPresets.contains { $0.id == store.selectedExportPreset } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                presets.frame(width: 216)
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    // 顶部概览头：缩略图 + 张数 + 格式与目标路径摘要
                    HStack(spacing: 14) {
                        if let first = store.targets.first {
                            LocalPhoto(path: first.previewPath ?? first.imported.thumbnail, fill: true)
                                .frame(width: 60, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.14), lineWidth: 1))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("导出 \(store.targets.count) 张照片")
                                .font(.system(size: 17, weight: .semibold))
                            Text("\(formatSummary) · \(sampleName)  →  \(Self.folderTitle(store.exportFolder))")
                                .font(.caption)
                                .foregroundStyle(Color(white: 0.62))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 22).padding(.vertical, 16)
                    .background(Color(white: 0.13))
                    Divider()
                    ScrollView {
                        VStack(spacing: 10) {
                            location
                            fileNaming
                            fileSettings
                            sizing
                            sharpening
                            metadata
                            watermark
                            infoBar
                        }.padding(.horizontal, 22).padding(.vertical, 16)
                    }
                }
                .background(Color(white: 0.145))
            }
            Divider()
            HStack(spacing: 10) {
                Text("目标文件夹：\(store.exportFolder)")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("导出 \(store.targets.count) 张") { store.export() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(!canExport)
            }.padding(.horizontal, 22).padding(.vertical, 13).background(Color(white: 0.125))
        }
        .frame(width: 860, height: 660)
        // 打开窗口时焦点不落在输入框里，否则占位文字上一直有光标。
        .focusable(false)
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
        .alert("存为预设", isPresented: $naming) {
            TextField("预设名称", text: $newPresetName)
            Button("存储") { store.addExportPreset(named: newPresetName); newPresetName = "" }
            Button("取消", role: .cancel) { newPresetName = "" }
        }
    }

    private var canExport: Bool {
        let o = store.exportOptions
        if let rename = o.rename, rename.text.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if let mark = o.watermark, mark.text.trimmingCharacters(in: .whitespaces).isEmpty, mark.logo == nil { return false }
        if let subfolder = o.subfolder, subfolder.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        return !store.targets.isEmpty
    }

    // MARK: 预设

    private var presets: some View {
        VStack(alignment: .leading, spacing: 2) {
            presetHeader("内置预设")
            ForEach(ExportPreset.builtins) { presetRow($0) }
            presetHeader("用户预设").padding(.top, 12)
            if store.exportPresets.isEmpty {
                Text("把当前设置存起来，下次一键用").font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.top, 2)
            }
            ScrollView { VStack(spacing: 2) { ForEach(store.exportPresets) { presetRow($0) } } }
            Spacer(minLength: 8)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button { naming = true } label: { Text("存为预设…").frame(maxWidth: .infinity) }
                    Button { store.removeSelectedExportPreset() } label: { Image(systemName: "trash") }
                        .disabled(!isUserPreset).help("删除这个用户预设")
                }
                HStack(spacing: 6) {
                    Button { store.importExportPreset() } label: { Text("导入…").frame(maxWidth: .infinity) }
                    Button { store.exportExportPreset() } label: { Text("导出…").frame(maxWidth: .infinity) }
                        .help("把当前设置存成文件，发给同事")
                }
            }
        }.padding(14).background(Color(white: 0.125))
    }

    private func presetHeader(_ title: String) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 2)
    }

    private func presetRow(_ preset: ExportPreset) -> some View {
        let on = store.selectedExportPreset == preset.id
        return Button { store.selectExportPreset(preset) } label: {
            Text(preset.name).lineLimit(1).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: 分组

    private var location: some View {
        section("location", "导出位置", summary: Self.folderTitle(store.exportFolder)) {
            row("文件夹") {
                Text(store.exportFolder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Button("选择…") { store.chooseExportFolder() }
            }
            row("子文件夹") {
                TextField("留空时，多张会新建带时间的文件夹", text: Binding(get: { store.exportOptions.subfolder ?? "" }, set: { store.exportOptions.subfolder = $0.isEmpty ? nil : $0 }))
                    .textFieldStyle(.roundedBorder).frame(width: 300)
            }
            row("现有文件") {
                Picker("现有文件", selection: options.onConflict) {
                    Text("新文件自动改名").tag("rename")
                    Text("跳过").tag("skip")
                }.labelsHidden().fixedSize()
            }
        }
    }

    private static func folderTitle(_ path: String) -> String {
        path == FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ? "桌面" : (path as NSString).lastPathComponent
    }

    private var fileNaming: some View {
        let rename = Binding<Bool>(get: { store.exportOptions.rename != nil },
                                   set: { store.exportOptions.rename = $0 ? ExportRename(text: "照片") : nil })
        return section("name", "文件命名", summary: sampleName) {
            row("文件名") {
                Picker("文件名", selection: rename) {
                    Text("保留原文件名").tag(false)
                    Text("自定名称加序号").tag(true)
                }.labelsHidden().fixedSize()
            }
            if store.exportOptions.rename != nil {
                row("名称") {
                    TextField("名称", text: Binding(get: { store.exportOptions.rename?.text ?? "" }, set: { store.exportOptions.rename?.text = $0 }))
                        .textFieldStyle(.roundedBorder).frame(width: 240)
                }
                row("起始编号") {
                    TextField("起始编号", value: Binding(get: { store.exportOptions.rename?.start ?? 1 }, set: { store.exportOptions.rename?.start = max($0, 0) }), format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                }
            }
        }
    }

    private var sampleName: String {
        let suffix = isJPEG ? ".jpg" : store.exportOptions.format == "psd" ? ".psd" : store.exportOptions.format == "raw_xmp" ? "（原扩展名）" : ".png"
        if let rename = store.exportOptions.rename { return "\(rename.text)-\(String(format: "%04d", rename.start))\(suffix)" }
        return ((store.targets.first?.imported.name ?? "") as NSString).deletingPathExtension + suffix
    }

    private var formatSummary: String {
        if isJPEG { return "JPEG \(store.exportOptions.quality)%" }
        if store.exportOptions.format == "psd" { return "PSD \(store.exportOptions.psdDepth)位" }
        if store.exportOptions.format == "raw_xmp" { return "RAW + XMP" }
        return "PNG 无损"
    }

    private var fileSettings: some View {
        section("file", "文件设置", summary: isJPEG ? (store.exportOptions.maxFileKb.map { "JPEG，\($0) KB 以内" } ?? "JPEG，品质 \(store.exportOptions.quality)") : store.exportOptions.format == "psd" ? "PSD 分层 · \(store.exportOptions.psdDepth) 位" : store.exportOptions.format == "raw_xmp" ? "RAW 加 XMP" : "PNG") {
            VStack(alignment: .leading, spacing: 6) {
                Text("导出格式").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                SegmentedChoice(options: [
                    .init(value: "jpeg", title: "JPEG"),
                    .init(value: "png", title: "PNG"),
                    .init(value: "psd", title: "PSD 分层"),
                    .init(value: "raw_xmp", title: "RAW + XMP")
                ], selection: Binding(get: { store.exportOptions.format ?? "jpeg" }, set: { store.exportOptions.format = $0 }), height: 34)
            }
            if store.exportOptions.format == "psd" {
                row("位深") {
                    Picker("PSD 位深", selection: $store.exportOptions.psdDepth) {
                        Text("8 位／通道").tag(8)
                        Text("16 位／通道").tag(16)
                    }.labelsHidden().fixedSize().accessibilityIdentifier("export-psd-depth")
                }
                row("图层") { Text("原图、移除杂物、AI 改图、调色结果各一层").foregroundStyle(.secondary) }
            }
            if store.exportOptions.format == "raw_xmp" {
                row("说明") { Text("拷贝原始 RAW，同名 XMP 保存部分全局调色、曲线、锐化和构图").foregroundStyle(.secondary) }
                row("") { Text("跨软件的调色为近似对应。局部调整、修补和 AI 改图的效果可用 PSD 保存").foregroundStyle(.secondary) }
                if store.targets.contains(where: { abs($0.parameters.angle) >= 0.01 }) {
                    row("构图") { Text("带自由角度的照片可用 PSD 保存准确取景。").foregroundStyle(.secondary) }
                }
            }
            if isJPEG {
                row("品质") {
                    ProSliderTrack(value: Binding(
                        get: { Double(store.exportOptions.quality) },
                        set: { store.exportOptions.quality = Int(round($0)) }
                    ), range: 40...100, title: "品质", reset: 92, onEnd: {})
                        .frame(width: 220)
                    Text("\(store.exportOptions.quality)%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                }
                row("文件大小") {
                    Toggle("限制为", isOn: Binding(get: { store.exportOptions.maxFileKb != nil }, set: { store.exportOptions.maxFileKb = $0 ? 1024 : nil })).toggleStyle(.checkbox)
                    if store.exportOptions.maxFileKb != nil {
                        TextField("上限", value: Binding(get: { store.exportOptions.maxFileKb ?? 1024 }, set: { store.exportOptions.maxFileKb = min(max($0, 50), 200000) }), format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                        Text("KB 以内").foregroundStyle(.secondary)
                    }
                }
            }
            row("色彩空间") { Text("sRGB").foregroundStyle(.secondary) }
            if store.exportOptions.format != "raw_xmp" {
                row("调色") {
                    Toggle("同时导出 LUT（.cube）", isOn: options.lut)
                        .toggleStyle(.checkbox).accessibilityIdentifier("export-cube")
                }
                if store.exportOptions.lut {
                    row("") {
                        Text("仅近似保存全局颜色与影调，含已导入的 LUT。局部修图和人像请用成片或 PSD。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if store.targets.contains(where: { !$0.parameters.lutId.isEmpty }) {
                row("LUT") { Text("XMP 不含导入的 LUT，请改用成片或 PSD。").foregroundStyle(.secondary) }
            }
        }
    }

    private var sizing: some View {
        let resize = Binding<Bool>(get: { store.exportOptions.longEdge > 0 },
                                   set: { store.exportOptions.longEdge = $0 ? 2048 : 0 })
        return section("size", "调整图像大小", summary: store.exportOptions.longEdge > 0 ? "长边 \(store.exportOptions.longEdge) 像素" : "原尺寸") {
            row("尺寸") {
                Picker("尺寸", selection: resize) {
                    Text("原尺寸").tag(false)
                    Text("限制长边").tag(true)
                }.labelsHidden().fixedSize()
            }
            if store.exportOptions.longEdge > 0 {
                row("长边") {
                    TextField("长边", value: Binding(get: { store.exportOptions.longEdge }, set: { store.exportOptions.longEdge = min(max($0, 1), 20000) }), format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                    Text("像素，只缩小不放大").foregroundStyle(.secondary)
                }
            }
        }
    }

    private static let sharpenTitles = ["none": "不锐化", "screen": "屏幕", "print": "打印"]

    private var sharpening: some View {
        section("sharpen", "输出锐化", summary: Self.sharpenTitles[store.exportOptions.sharpen] ?? "") {
            row("用途") {
                Picker("用途", selection: options.sharpen) {
                    Text("不锐化").tag("none")
                    Text("屏幕").tag("screen")
                    Text("打印").tag("print")
                }.labelsHidden().fixedSize()
            }
        }
    }

    private var metadata: some View {
        section("metadata", "元数据", summary: store.exportOptions.metadata ? "保留拍摄信息" : "不保留") {
            row("拍摄信息") {
                Toggle("保留相机、镜头和时间", isOn: options.metadata).toggleStyle(.checkbox)
            }
        }
    }

    private static let positions = [("bottom_right", "右下"), ("bottom_left", "左下"), ("top_right", "右上"), ("top_left", "左上"), ("center", "居中")]

    private var watermark: some View {
        let enabled = Binding<Bool>(get: { store.exportOptions.watermark != nil },
                                    set: { store.exportOptions.watermark = $0 ? ExportWatermark() : nil })
        return section("mark", "添加水印", summary: watermarkSummary) {
            row("水印") { Toggle("添加水印", isOn: enabled).toggleStyle(.checkbox) }
            if store.exportOptions.watermark != nil {
                row("文字") {
                    TextField("水印文字", text: Binding(get: { store.exportOptions.watermark?.text ?? "" }, set: { store.exportOptions.watermark?.text = $0 }))
                        .textFieldStyle(.roundedBorder).frame(width: 240)
                }
                row("图片") {
                    if let logo = store.exportOptions.watermark?.logo {
                        Text((logo as NSString).lastPathComponent).lineLimit(1).foregroundStyle(.secondary)
                        Button("移除") { store.exportOptions.watermark?.logo = nil }
                    }
                    Button("选择…") { chooseLogo() }
                }
                row("位置") {
                    Picker("位置", selection: Binding(get: { store.exportOptions.watermark?.position ?? "bottom_right" }, set: { store.exportOptions.watermark?.position = $0 })) {
                        ForEach(Self.positions, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden().fixedSize()
                }
                row("大小") {
                    ProSliderTrack(value: Binding(
                        get: { store.exportOptions.watermark?.size ?? 0.04 },
                        set: { store.exportOptions.watermark?.size = $0 }
                    ), range: 0.015...0.15, title: "水印大小", reset: 0.04, onEnd: {})
                        .frame(width: 220)
                    Text("\(Int(round((store.exportOptions.watermark?.size ?? 0.04) * 1000)))").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                }
                row("不透明度") {
                    ProSliderTrack(value: Binding(
                        get: { store.exportOptions.watermark?.opacity ?? 0.6 },
                        set: { store.exportOptions.watermark?.opacity = $0 }
                    ), range: 0.1...1, title: "不透明度", reset: 0.6, onEnd: {})
                        .frame(width: 220)
                    Text("\(Int((store.exportOptions.watermark?.opacity ?? 0.6) * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                }
            }
        }
    }

    private var watermarkSummary: String {
        guard let mark = store.exportOptions.watermark else { return "无" }
        return Self.positions.first { $0.0 == mark.position }?.1 ?? ""
    }

    private func chooseLogo() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg]
        if panel.runModal() == .OK, let url = panel.url { store.exportOptions.watermark?.logo = url.path }
    }

    private var infoBar: some View {
        section("bar", "出片信息条", summary: store.exportOptions.infoBar ? "添加" : "无") {
            row("信息条") { Toggle("在照片下方添加拍摄信息", isOn: options.infoBar).toggleStyle(.checkbox) }
            if store.exportOptions.infoBar {
                row("地点") { TextField("地点", text: options.place).textFieldStyle(.roundedBorder).frame(width: 240) }
            }
        }
    }

    // MARK: 版式

    private func section<Content: View>(_ id: String, _ title: String, summary: String, @ViewBuilder content: () -> Content) -> some View {
        let expanded = open.contains(id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expanded { open.remove(id) } else { open.insert(id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(title).font(.body.weight(.semibold))
                    Spacer(minLength: 12)
                    Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }.padding(.horizontal, 14).frame(height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(summary)
            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 10, content: content).padding(14)
            }
        }
        .background(Color(white: 0.175), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
            content()
            Spacer(minLength: 0)
        }.font(.callout)
    }
}
