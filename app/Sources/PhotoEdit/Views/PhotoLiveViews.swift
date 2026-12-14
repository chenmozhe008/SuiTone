import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhotoLiveSheet: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) var dismiss
    @State private var settings = PhotoLiveSettings()
    @State private var selectedScene = PhotoLiveScene.speaker
    @State private var fileError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("照片直播").font(.title2.weight(.semibold))
            Text("后台收片、修图、复核。不会切换你正在编辑的照片。")
                .font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                GridRow {
                    Text("收片文件夹")
                    pathRow(settings.incoming) { chooseFolder { settings.incoming = $0 } }
                }
                GridRow {
                    Text("")
                    Toggle("包括已有照片", isOn: $settings.includeExisting).toggleStyle(.checkbox)
                }
                GridRow {
                    Text("处理方式")
                    Picker("",selection:$settings.mode) {
                        ForEach(PhotoLiveMode.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("交付文件夹")
                    pathRow(settings.destination) {
                        chooseFolder {
                            settings.destination = $0
                            settings.allowPublish = false
                        }
                    }
                }
                if !settings.destination.isEmpty {
                    GridRow {
                        Text("")
                        Toggle("确认写入此文件夹", isOn: $settings.allowPublish).toggleStyle(.checkbox)
                    }
                }
            }.font(.callout).disabled(store.photoLiveState.running)
            Text("不确认交付目录时只生成本地成片。随心不会登录或上传；外部软件可能会读取你指定的目录。")
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("活动方案") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("场景",selection:$selectedScene) {
                            ForEach(PhotoLiveScene.allCases){ Text($0.title).tag($0) }
                        }.frame(maxWidth: 210)
                        Button("使用当前照片参数") {
                            guard let current = store.current else { return }
                            let params = current.parameters
                            let scene = selectedScene.rawValue
                            settings.recipes[selectedScene.rawValue] = [
                                "exposure":params.exposure,"temperature":params.temperature,
                                "tint":params.tint, "highlights":params.highlights,
                                "group_face_balance":params.groupFaceBalance,
                                "contrast":params.contrast, "saturation":params.saturation,
                                "vibrance":params.vibrance, "light":params.light
                            ]
                            Task {
                                struct Sample: Decodable { var skin:[String:Double] }
                                if let result:Sample=try? await store.engine.request("photo-live/sample",body:["id":current.assetID]),
                                   settings.recipes[scene] != nil {
                                    settings.recipes[scene]?.merge(result.skin) { _, newest in newest }
                                }
                            }
                        }.disabled(store.current == nil)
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
                    HStack {
                        Text("已绑定 \(settings.recipes.count) / 5 个场景").foregroundStyle(.secondary)
                        Button("导入方案…", action: loadEvent)
                        Button("存为方案…", action: saveEvent)
                    }
                }.font(.callout).padding(.top, 8).disabled(store.photoLiveState.running)
            }
            if let error=fileError ?? store.photoLiveWarning ?? store.photoLiveState.warning {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                if store.photoLiveState.running {
                    Button(store.photoLiveState.paused ? "继续" : "暂停") {
                        Task { await store.pausePhotoLive() }
                    }
                    Button("停止监听") { Task { await store.stopPhotoLive() } }
                } else {
                    Button("开始监听") {
                        Task {
                            await store.startPhotoLive(settings)
                            if store.photoLiveState.running { dismiss() }
                        }
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(settings.incoming.isEmpty || store.photoLivePending)
                }
            }
        }.padding(24).frame(width: 530).onAppear { settings=store.photoLiveSettings }
    }

    private func pathRow(_ path: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(path.isEmpty ? "未选择" : path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Button("选择…", action:action)
        }
    }

    private func chooseFolder(onChange: (String) -> Void) {
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true
        panel.canChooseFiles=false
        if panel.runModal() == .OK, let url=panel.url { onChange(url.path) }
    }

    private func loadEvent() {
        let panel=NSOpenPanel()
        if let type=UTType(filenameExtension:"suievent") { panel.allowedContentTypes=[type] }
        guard panel.runModal() == .OK, let file=panel.url else { return }
        do {
            guard file.pathExtension.lowercased()=="suievent" else {
                throw CocoaError(.fileReadUnknown)
            }
            let attributes=try file.resourceValues(forKeys:[.fileSizeKey])
            guard let count=attributes.fileSize, count<=256*1024 else { throw CocoaError(.fileReadTooLarge) }
            let parsed=try JSONDecoder().decode(EventRecipeFile.self,from:Data(contentsOf:file))
            guard parsed.version==1, parsed.recipes.keys.allSatisfy({PhotoLiveScene(rawValue:$0) != nil}) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            settings.recipes=parsed.recipes
            fileError=nil
        } catch { fileError="无法打开活动方案，原设置未改。" }
    }

    private func saveEvent() {
        let panel=NSSavePanel()
        if let type=UTType(filenameExtension:"suievent") { panel.allowedContentTypes=[type] }
        panel.nameFieldStringValue="我的活动.suievent"
        guard panel.runModal() == .OK, let file=panel.url else { return }
        do {
            let data=try JSONEncoder().encode(EventRecipeFile(recipes:settings.recipes))
            try data.write(to:file,options:.atomic)
            fileError=nil
        } catch { fileError="活动方案未能保存。" }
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
