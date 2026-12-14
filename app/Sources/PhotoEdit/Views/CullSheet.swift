import SwiftUI
import AppKit

/// 筛片建议：分析只产生建议，用户在这里改判、点应用才写入标记。
struct CullSheet: View {
    @Bindable var store: WorkspaceStore
    @State private var criteria = CullCriteria()
    @State private var overrides: [String: Bool] = [:]
    @State private var compareGroup: Int?
    @State private var similarGroups: [WorkspaceStore.SimilarFaceGroup] = []
    @State private var activeSimilar: Int?
    @State private var lookingForPeople = false
    @State private var similarHint = ""
    @State private var eyesOnly = false
    @State private var proposedSkin: [PhotoRecord] = []
    @State private var confirmSkin = false
    @State private var groupByScene = true
    @State private var activeSceneFilter: String? = nil
    @Environment(\.dismiss) private var dismiss

    private var ids: [String] { store.photos.filter { store.cullMetrics[$0.assetID] != nil }.map(\.id) }
    private var metrics: [String: CullMetrics] {
        Dictionary(uniqueKeysWithValues: store.photos.compactMap { p in store.cullMetrics[p.assetID].map { (p.id, $0) } })
    }
    private var verdicts: [String: CullVerdict] {
        CullDecider.decide(ids: ids, metrics: metrics, groups: store.cullGroups, criteria: criteria)
    }
    private var analyzing: Bool { store.cullAnalysisRunning }
    private var eyesUnavailable: Bool { metrics.values.contains { !$0.eyesChecked } }

    var body: some View {
        let current = verdicts
        let picks = ids.filter { overrides[$0] ?? current[$0]?.pick ?? true }.count
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                criteriaPanel(picks: picks, total: ids.count).frame(width: 268)
                Divider()
                results(current)
            }
            Divider()
            HStack(spacing: 8) {
                Text("只写留用和排除标记，不删除照片；已手动标记的照片不变。").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") { apply(current) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(ids.isEmpty || analyzing)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 1120, height: 760)
        .onAppear { Task { await store.analyzeForCulling() } }
        .onChange(of: store.photos.count) { _, _ in Task { await store.analyzeForCulling() } }
        .sheet(isPresented: Binding(get: { compareGroup != nil }, set: { if !$0 { compareGroup = nil; eyesOnly = false } })) {
            compareView
        }
        .alert("以第一张留用照片为样张？", isPresented: $confirmSkin) {
            Button("取消", role: .cancel) { proposedSkin = [] }
            Button("匹配肤色") {
                if let sample = proposedSkin.first { store.alignCullSkin(sample: sample, targets: Array(proposedSkin.dropFirst())) }
                proposedSkin = []
                dismiss()
            }
        } message: {
            Text("只匹配其余 \(max(0, proposedSkin.count-1)) 张入选照片的脸部肤色。样张、背景和取景不变。")
        }
    }

    private func apply(_ current: [String: CullVerdict]) {
        var decisions: [String: Bool] = [:]
        for id in ids { decisions[id] = overrides[id] ?? current[id]?.pick ?? true }
        store.applyCull(decisions)
        dismiss()
    }

    // MARK: 标准

    private func criteriaPanel(picks: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("筛片建议").font(.title2.weight(.semibold))
            if analyzing {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(store.cullProgress), total: Double(max(store.photos.count, 1))).controlSize(.small)
                    Text("正在分析 \(store.cullProgress)/\(store.photos.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 18) {
                    count("入选", picks)
                    count("排除", total - picks)
                }
            }
            Divider()
            criterion("闭眼", detail: eyesUnavailable ? "看不清的眼部留待复核" : "每张脸单独判断", isOn: $criteria.closedEyes, value: $criteria.eyeSensitivity)
            criterion("虚焦", detail: "和这批照片的清晰度比较", isOn: $criteria.blurry, value: $criteria.blurSensitivity)
            Toggle("过曝和欠曝", isOn: $criteria.exposure).toggleStyle(.checkbox).font(.body.weight(.medium))
            Toggle("连拍参考表情", isOn: $criteria.considerExpression).toggleStyle(.checkbox).font(.body.weight(.medium))
            Toggle("本图集后台筛片", isOn: Binding(get: { store.cullBackgroundEnabled }, set: store.setCullBackground))
                .toggleStyle(.checkbox).font(.body.weight(.medium))
                .help("打开后，新导入的照片可边编辑边检查。只给建议，不自动标记。")
            VStack(alignment: .leading, spacing: 3) {
                Toggle("连拍只留最好的一张", isOn: $criteria.burst).toggleStyle(.checkbox).font(.body.weight(.medium))
                Text("按拍摄时间和画面相似度分组").font(.callout).foregroundStyle(.secondary).padding(.leading, 22)
            }
            if !sceneCounts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("场景分组").font(.callout.weight(.semibold))
                    Button { activeSceneFilter = nil } label: {
                        HStack {
                            Label("全部照片", systemImage: "square.grid.2x2").font(.callout)
                            Spacer()
                            Text("\(ids.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(activeSceneFilter == nil ? Color(white: 0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    ForEach(sceneCounts, id: \.key) { item in
                        Button { activeSceneFilter = (activeSceneFilter == item.key ? nil : item.key) } label: {
                            HStack {
                                Label(CullMetrics.sceneTitle(item.key), systemImage: CullMetrics.sceneIcon(item.key)).font(.callout)
                                Spacer()
                                Text("\(item.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(activeSceneFilter == item.key ? Color(white: 0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Spacer()
            Button(lookingForPeople ? "正在找相似人物…" : "在本机找相似人物") {
                lookingForPeople = true
                similarHint = ""
                let album = store.currentAlbumID
                Task {
                    defer { lookingForPeople = false }
                    do {
                        let found = try await store.findSimilarCullFaces()
                        guard store.currentAlbumID == album else { return }
                        similarGroups = found
                        if found.isEmpty { similarHint = "没有足够接近的候选。"; activeSimilar = nil }
                    } catch { similarHint = error.localizedDescription }
                }
            }.disabled(lookingForPeople || analyzing || ids.count < 2)
                .help("只作匿名候选，不认定身份，不上传或保存人脸特征")
            if !similarGroups.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(similarGroups) { group in
                            Button { activeSimilar = activeSimilar == group.id ? nil : group.id } label: {
                                VStack(spacing: 4) {
                                    if let path = group.examplePath {
                                        LocalPhoto(path: path).frame(width: 36, height: 36)
                                    } else { Image(systemName: "person.crop.circle") }
                                    Text("\(group.photos.count) 张").font(.caption2)
                                }.padding(4)
                            }.buttonStyle(.bordered)
                                .tint(activeSimilar == group.id ? .accentColor : .secondary)
                        }
                    }
                }
                if activeSimilar != nil {
                    Button("退出人物筛选") { activeSimilar = nil }.font(.caption)
                }
                Text("相似候选，请人工复核").font(.caption).foregroundStyle(.secondary)
            }
            if !similarHint.isEmpty { Text(similarHint).font(.caption).foregroundStyle(.secondary) }
            Button("恢复建议") { overrides = [:] }.disabled(overrides.isEmpty)
                .help("撤销在右边的所有改判")
        }.padding(20).frame(maxHeight: .infinity, alignment: .top).background(Color(white: 0.125))
    }

    private var sceneCounts: [(key: String, count: Int)] {
        let grouped = Dictionary(grouping: ids) { metrics[$0]?.sceneKey ?? "scene" }
        return CullMetrics.sceneOrder.compactMap { key in
            guard let list = grouped[key], !list.isEmpty else { return nil }
            return (key: key, count: list.count)
        }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(value)").font(.title.weight(.semibold)).monospacedDigit()
            Text(title).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func criterion(_ title: String, detail: String, isOn: Binding<Bool>, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: isOn).toggleStyle(.checkbox).font(.body.weight(.medium))
            Text(detail).font(.callout).foregroundStyle(.secondary).padding(.leading, 22)
            HStack(spacing: 8) {
                Text("宽松").font(.callout).foregroundStyle(.secondary)
                ProSliderTrack(value: value, range: 0...1, title: title, reset: 0.5, onEnd: {})
                    .disabled(!isOn.wrappedValue)
                    .opacity(isOn.wrappedValue ? 1 : 0.45)
                Text("严格").font(.callout).foregroundStyle(.secondary)
            }.padding(.leading, 22)
        }
    }

    // MARK: 结果

    /// 支持「按场景分组」把同类照片真正放一起（带一键选中该组去调色），或切回原顺序。
    private func results(_ current: [String: CullVerdict]) -> some View {
        let analyzed = store.photos.filter { photo in
            guard ids.contains(photo.id) else { return false }
            if let similar = similarGroups.first(where: { $0.id == activeSimilar }),
               !similar.photos.contains(photo.id) { return false }
            if let filter = activeSceneFilter { return (metrics[photo.id]?.sceneKey ?? "scene") == filter }
            return true
        }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("排列方式", selection: $groupByScene) {
                    Text("按场景分组").tag(true)
                    Text("按原顺序").tag(false)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if let filter = activeSceneFilter {
                    Text("当前仅显示：\(CullMetrics.sceneTitle(filter))（\(analyzed.count) 张）")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 18).padding(.vertical, 10).background(Color(white: 0.145))
            Divider()
            ScrollView {
                if groupByScene {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(CullMetrics.sceneOrder, id: \.self) { key in
                            let items = analyzed.filter { (metrics[$0.id]?.sceneKey ?? "scene") == key }
                            if !items.isEmpty {
                                let pickedItems = items.filter { overrides[$0.id] ?? current[$0.id]?.pick ?? true }
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Label(CullMetrics.sceneTitle(key), systemImage: CullMetrics.sceneIcon(key))
                                            .font(.headline)
                                        Text("\(pickedItems.count) / \(items.count) 张入选")
                                            .font(.callout).foregroundStyle(.secondary)
                                        Spacer()
                                        if ["portrait", "group", "stage"].contains(key),
                                           (2...61).contains(pickedItems.count) {
                                            Button("匹配本组肤色…") {
                                                proposedSkin = pickedItems
                                                confirmSkin = true
                                            }.buttonStyle(.bordered).controlSize(.small)
                                        }
                                        if !pickedItems.isEmpty {
                                            Button("选中本组去裁切") {
                                                openGroup(pickedItems, tab: "crop")
                                            }.buttonStyle(.bordered).controlSize(.small)
                                                .help("选中本组入选照片，进入裁切页选择比例")
                                                .accessibilityIdentifier("cull-group-crop-" + key)
                                            Button("选中本组去调色") {
                                                selectGroupForGrading(pickedItems, current: current)
                                            }.buttonStyle(.bordered).controlSize(.small)
                                                .help("应用筛片结果，并在主界面选中这一组入选照片方便统一调色")
                                        }
                                    }
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) {
                                        ForEach(items) { photo in tile(photo, current[photo.id]) }
                                    }
                                }
                            }
                        }
                    }.padding(18)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) {
                        ForEach(analyzed) { photo in tile(photo, current[photo.id]) }
                    }.padding(18)
                }
            }.background(Color(white: 0.16))
        }
    }

    private func selectGroupForGrading(_ items: [PhotoRecord], current: [String: CullVerdict]) {
        var decisions: [String: Bool] = [:]
        for id in ids { decisions[id] = overrides[id] ?? current[id]?.pick ?? true }
        store.applyCull(decisions)
        openGroup(items, tab: "chat")
    }

    private func openGroup(_ items: [PhotoRecord], tab: String) {
        store.selectedIDs = Set(items.map(\.id))
        if let first = items.first { store.activate(first.id) }
        store.grid = false
        store.inspectorTab = tab
        dismiss()
    }

    private func tile(_ photo: PhotoRecord, _ verdict: CullVerdict?) -> some View {
        let pick = overrides[photo.id] ?? verdict?.pick ?? true
        let group = store.cullGroups[photo.id]
        return VStack(alignment: .leading, spacing: 6) {
            LocalPhoto(path: photo.imported.thumbnail).frame(height: 128).frame(maxWidth: .infinity)
                .background(Color(white: 0.1)).clipShape(RoundedRectangle(cornerRadius: 6))
                .opacity(pick ? 1 : 0.45)
                .overlay(alignment: .topTrailing) {
                    Button { overrides[photo.id] = !pick } label: {
                        Label(pick ? "入选" : "排除", systemImage: pick ? "flag.fill" : "xmark")
                            .font(.callout.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).frame(height: 26)
                            .background(pick ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.black.opacity(0.78)), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).padding(6).help("点一下改判")
                }
                .overlay(alignment: .topLeading) {
                    if let group {
                        Label("\(group + 1)", systemImage: "square.stack").font(.callout.weight(.medium)).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 24).background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6)).padding(6)
                            .help("连拍第 \(group + 1) 组")
                    }
                }
            Text(photo.imported.name).font(.callout).lineLimit(1).truncationMode(.middle)
            let needsEyeReview = criteria.closedEyes && (metrics[photo.id]?.faces.contains { $0.blink == nil } == true)
            Text(reasonText(verdict, pick: pick, needsEyeReview: needsEyeReview)).font(.callout).lineLimit(1)
                .foregroundStyle(verdict?.reasons.isEmpty == false || needsEyeReview ? Color.orange : Color.secondary)
            if let quality = metrics[photo.id]?.qualityHints?.first {
                Text(quality).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if criteria.considerExpression, let expression = metrics[photo.id]?.faces.compactMap(\.expression).first,
               let hint = expression.tags.first {
                Text(hint + " · 供复核").font(.caption).foregroundStyle(.secondary)
            }
            if let group, store.cullGroups.values.filter({ $0 == group }).count > 1 {
                Button("对比连拍") { compareGroup = group }.font(.caption)
            }
            if let hint = metrics[photo.id]?.cropHint, !hint.isEmpty {
                Text(hint).font(.caption).foregroundStyle(Color(red: 0.55, green: 0.78, blue: 1.0)).lineLimit(1)
            }
            if let faces = verdict?.closedFaces, !faces.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(faces.prefix(4).enumerated()), id: \.offset) { _, face in
                        if let crop = face.crop {
                            LocalPhoto(path: crop).frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
        }.padding(8).background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 8))
    }

    private var compareView: some View {
        let items = store.photos.filter { store.cullGroups[$0.id] == compareGroup }.prefix(6)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("连拍对比").font(.headline)
                Spacer()
                Toggle("眼部 100%", isOn: $eyesOnly)
                Button("完成") { compareGroup = nil; eyesOnly = false }
            }
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(items)) { photo in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(photo.imported.name).font(.caption)
                            if eyesOnly {
                                if let crop = metrics[photo.id]?.faces.compactMap(\.eyeCrop).first,
                                   let bitmap = NSImage(contentsOfFile: crop),
                                   let rep = bitmap.representations.first {
                                    let scale = NSScreen.main?.backingScaleFactor ?? 1
                                    Image(nsImage: bitmap).resizable().interpolation(.none)
                                        .frame(width: CGFloat(rep.pixelsWide) / scale,
                                               height: CGFloat(rep.pixelsHigh) / scale)
                                } else { Text("眼部无法可靠定位").foregroundStyle(.secondary) }
                            } else {
                                LocalPhoto(path: photo.imported.thumbnail).frame(width: 250, height: 240)
                            }
                        }
                    }
                }
            }
        }.padding(20).frame(width: 900, height: 390)
    }

    private func reasonText(_ verdict: CullVerdict?, pick: Bool, needsEyeReview: Bool) -> String {
        if let reasons = verdict?.reasons, !reasons.isEmpty { return reasons.map(\.rawValue).joined(separator: "、") }
        if !pick { return "手动排除" }
        return needsEyeReview ? "眼部待复核" : "没发现问题"
    }
}

/// 快捷键一览：⌘/，和 Lightroom 同一个键。
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private static let groups: [(String, [(String, String)])] = [
        ("筛片", [("P", "留用"), ("X", "排除"), ("U", "取消标记"), ("Caps Lock", "打开时标记后自动跳下一张"), ("← →", "上一张、下一张")]),
        ("视图", [("G", "网格"), ("D 或 E", "单张"), ("Y", "左右对比"), ("\\", "显示原图")]),
        ("工具", [("R", "裁切"), ("Q", "移除杂物")]),
        ("设置", [("⌘U", "自动调整"), ("⇧⌘C", "拷贝设置"), ("⇧⌘V", "粘贴设置"), ("⇧⌘S", "同步设置"), ("⌥⇧⌘M", "匹配曝光"), ("⇧⌘R", "复原原图")]),
        ("文件", [("⇧⌘I", "导入"), ("⇧⌘E", "导出"), ("⌘E", "在 Photoshop 中编辑"), ("⌘A", "全选"), ("⌘D", "取消全选")]),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("快捷键").font(.title2.weight(.semibold))
            HStack(alignment: .top, spacing: 36) {
                column(Array(Self.groups.prefix(3)))
                column(Array(Self.groups.suffix(2)))
            }
            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(26).frame(width: 640)
    }
    private func column(_ groups: [(String, [(String, String)])]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups, id: \.0) { group in
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.0).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(group.1, id: \.0) { item in
                        HStack(spacing: 10) {
                            Text(item.0).font(.callout.weight(.medium)).frame(width: 84, alignment: .leading)
                            Text(item.1).font(.callout)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
