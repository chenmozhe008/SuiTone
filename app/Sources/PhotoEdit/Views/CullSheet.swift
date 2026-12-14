import SwiftUI
import AppKit

/// 筛片建议：独立可拖动缩放窗口；左右分栏各自独立滚动，顶栏与底栏永久固定，永不溢出卡死。
struct CullSheet: View {
    private enum StatusFilter: String, CaseIterable, Identifiable {
        case all, picked, excluded
        var id: String { rawValue }
    }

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
    @State private var statusFilter: StatusFilter = .all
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
        let excludedCount = max(0, ids.count - picks)

        VStack(spacing: 0) {
            // 顶部永久固定工具条：三态统计筛选 + 排列切换 + 人物聚类 + 重置
            topHeader(total: ids.count, picks: picks, excluded: excludedCount)
            Divider()

            // 中间双栏：左右各自独立 ScrollView，绝不撑破窗口
            HStack(spacing: 0) {
                criteriaSidebar
                    .frame(width: 276)
                    .frame(maxHeight: .infinity)
                Divider()
                resultsGrid(current)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider()

            // 底部永久固定操作栏：永不被挤出屏幕
            HStack(spacing: 10) {
                if analyzing {
                    ProgressView(value: Double(store.cullProgress), total: Double(max(store.photos.count, 1)))
                        .frame(width: 90).controlSize(.small)
                    Text("正在分析 \(store.cullProgress)/\(store.photos.count)…")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("点击照片即可改判；仅写入留用与排除标记，不删除原文件。")
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用 \(picks) 张入选标记") { apply(current) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(ids.isEmpty || analyzing)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Color(white: 0.12))
        }
        .frame(minWidth: 920, minHeight: 620)
        .background(Color(white: 0.14))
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

    // MARK: 顶栏

    private func topHeader(total: Int, picks: Int, excluded: Int) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                filterPill("全部", count: total, active: statusFilter == .all, dot: nil) { statusFilter = .all }
                filterPill("入选", count: picks, active: statusFilter == .picked, dot: ToolAccent.blue.border) { statusFilter = .picked }
                filterPill("排除", count: excluded, active: statusFilter == .excluded, dot: Color(red: 0.88, green: 0.36, blue: 0.34)) { statusFilter = .excluded }
            }
            .padding(3)
            .background(Color(white: 0.10), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.07), lineWidth: 1))

            Spacer(minLength: 8)

            SegmentedChoice(options: [
                .init(value: true, title: "按场景分组"),
                .init(value: false, title: "按原顺序")
            ], selection: $groupByScene, height: 30)
            .frame(width: 204)

            Spacer(minLength: 8)

            Button {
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
            } label: {
                HStack(spacing: 5) {
                    if lookingForPeople { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "person.2.crop.square.stack").font(.system(size: 11.5)) }
                    Text(lookingForPeople ? "聚类中…" : "找相似人物").font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(.horizontal, 10).frame(height: 28)
                .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.10), lineWidth: 1))
            }.buttonStyle(.plain)
                .disabled(lookingForPeople || analyzing || ids.count < 2)
                .help("只作匿名候选，不认定身份，不上传或保存人脸特征")

            Button {
                overrides = [:]
            } label: {
                Text("恢复建议")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(overrides.isEmpty ? Color(white: 0.42) : Color.white.opacity(0.88))
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(overrides.isEmpty ? Color(white: 0.16) : Color(white: 0.21), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(overrides.isEmpty ? 0.04 : 0.10), lineWidth: 1))
            }.buttonStyle(.plain)
                .disabled(overrides.isEmpty)
                .help("撤销在右边的所有手动改判")
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(Color(white: 0.125))
    }

    private func filterPill(_ title: String, count: Int, active: Bool, dot: Color?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                Text(title).font(.system(size: 12, weight: active ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(active ? Color.white.opacity(0.90) : Color(white: 0.54))
            }
            .foregroundStyle(active ? Color.white : Color(white: 0.74))
            .padding(.horizontal, 10).frame(height: 26)
            .background(active ? Color(white: 0.25) : Color.clear, in: RoundedRectangle(cornerRadius: 6.5))
            .contentShape(RoundedRectangle(cornerRadius: 6.5))
        }.buttonStyle(.plain)
    }

    // MARK: 左侧独立滚动标准栏

    private var criteriaSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !sceneCounts.isEmpty {
                    sidebarCard("场景导航") {
                        VStack(spacing: 3) {
                            sceneRow(title: "全部照片", icon: "square.grid.2x2", count: ids.count, active: activeSceneFilter == nil) {
                                activeSceneFilter = nil
                            }
                            ForEach(sceneCounts, id: \.key) { item in
                                sceneRow(title: CullMetrics.sceneTitle(item.key),
                                         icon: CullMetrics.sceneIcon(item.key),
                                         count: item.count,
                                         active: activeSceneFilter == item.key) {
                                    activeSceneFilter = (activeSceneFilter == item.key ? nil : item.key)
                                }
                            }
                        }
                    }
                }

                if !similarGroups.isEmpty || !similarHint.isEmpty {
                    sidebarCard("相似人物候选") {
                        if !similarGroups.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(spacing: 6) {
                                    ForEach(similarGroups) { group in
                                        let on = activeSimilar == group.id
                                        Button { activeSimilar = on ? nil : group.id } label: {
                                            VStack(spacing: 4) {
                                                if let path = group.examplePath {
                                                    LocalPhoto(path: path, fill: true).frame(width: 40, height: 40)
                                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                                } else {
                                                    Image(systemName: "person.crop.circle").font(.title2)
                                                }
                                                Text("\(group.photos.count) 张").font(.caption2.monospacedDigit())
                                            }
                                            .padding(5)
                                            .background(on ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.22)),
                                                        in: RoundedRectangle(cornerRadius: 8))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }.scrollIndicators(.hidden)
                            if activeSimilar != nil {
                                Button("退出人物筛选") { activeSimilar = nil }.buttonStyle(.link).font(.caption)
                            }
                            Text("匿名聚类候选，请人工复核").font(.caption2).foregroundStyle(.secondary)
                        }
                        if !similarHint.isEmpty {
                            Text(similarHint).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                sidebarCard("筛选标准") {
                    VStack(alignment: .leading, spacing: 12) {
                        criterion("闭眼检测", detail: eyesUnavailable ? "看不清的眼部留待复核" : "每张脸单独判断",
                                  isOn: $criteria.closedEyes, value: $criteria.eyeSensitivity)
                        Divider().opacity(0.35)
                        criterion("虚焦检测", detail: "与本批照片清晰度横向比较",
                                  isOn: $criteria.blurry, value: $criteria.blurSensitivity)
                        Divider().opacity(0.35)
                        Toggle("过曝与欠曝", isOn: $criteria.exposure).toggleStyle(.checkbox).font(.callout.weight(.medium))
                        Toggle("连拍参考表情", isOn: $criteria.considerExpression).toggleStyle(.checkbox).font(.callout.weight(.medium))
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("连拍只留最好的一张", isOn: $criteria.burst).toggleStyle(.checkbox).font(.callout.weight(.medium))
                            Text("按拍摄时间与画面相似度归组").font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                        }
                        Divider().opacity(0.35)
                        Toggle("新导入照片后台自动筛片", isOn: Binding(get: { store.cullBackgroundEnabled }, set: store.setCullBackground))
                            .toggleStyle(.checkbox).font(.callout.weight(.medium))
                            .help("打开后，新导入的照片可边编辑边检查，只给建议不自动标记。")
                    }
                }
            }
            .padding(14)
        }
        .background(Color(white: 0.125))
    }

    private func sidebarCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(white: 0.56))
                .padding(.horizontal, 2)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.165), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }

    private func sceneRow(title: String, icon: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? Color.white : Color(white: 0.64))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.white : Color(white: 0.84))
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(active ? Color.white.opacity(0.88) : Color(white: 0.52))
            }
            .padding(.horizontal, 9).frame(height: 30)
            .background(active ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: 6.5))
            .contentShape(RoundedRectangle(cornerRadius: 6.5))
        }.buttonStyle(.plain)
    }

    private var sceneCounts: [(key: String, count: Int)] {
        let grouped = Dictionary(grouping: ids) { metrics[$0]?.sceneKey ?? "scene" }
        return CullMetrics.sceneOrder.compactMap { key in
            guard let list = grouped[key], !list.isEmpty else { return nil }
            return (key: key, count: list.count)
        }
    }

    private func criterion(_ title: String, detail: String, isOn: Binding<Bool>, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(title, isOn: isOn).toggleStyle(.checkbox).font(.callout.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
            HStack(spacing: 6) {
                Text("宽松").font(.caption2).foregroundStyle(.secondary)
                ProSliderTrack(value: value, range: 0...1, title: title, reset: 0.5, onEnd: {})
                    .disabled(!isOn.wrappedValue)
                    .opacity(isOn.wrappedValue ? 1 : 0.45)
                Text("严格").font(.caption2).foregroundStyle(.secondary)
            }.padding(.leading, 20)
        }
    }

    // MARK: 右侧照片网格

    private func resultsGrid(_ current: [String: CullVerdict]) -> some View {
        let analyzed = store.photos.filter { photo in
            guard ids.contains(photo.id) else { return false }
            if let similar = similarGroups.first(where: { $0.id == activeSimilar }),
               !similar.photos.contains(photo.id) { return false }
            if let filter = activeSceneFilter, (metrics[photo.id]?.sceneKey ?? "scene") != filter { return false }
            let pick = overrides[photo.id] ?? current[photo.id]?.pick ?? true
            switch statusFilter {
            case .all: return true
            case .picked: return pick
            case .excluded: return !pick
            }
        }
        return ScrollView {
            if analyzed.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled").font(.largeTitle).foregroundStyle(.secondary)
                    Text(analyzing ? "正在分析照片清晰度与眼部表情…" : "当前筛选条件下没有照片")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.top, 90)
            } else if groupByScene {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(CullMetrics.sceneOrder, id: \.self) { key in
                        let items = analyzed.filter { (metrics[$0.id]?.sceneKey ?? "scene") == key }
                        if !items.isEmpty {
                            let pickedItems = items.filter { overrides[$0.id] ?? current[$0.id]?.pick ?? true }
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Label(CullMetrics.sceneTitle(key), systemImage: CullMetrics.sceneIcon(key))
                                        .font(.system(size: 14, weight: .semibold))
                                    Text("\(pickedItems.count) / \(items.count) 张入选")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    if ["portrait", "group", "stage"].contains(key),
                                       (2...61).contains(pickedItems.count) {
                                        groupAction("匹配肤色…") {
                                            proposedSkin = pickedItems
                                            confirmSkin = true
                                        }
                                    }
                                    if !pickedItems.isEmpty {
                                        groupAction("选中去裁切") {
                                            openGroup(pickedItems, tab: "crop")
                                        }.accessibilityIdentifier("cull-group-crop-" + key)
                                        groupAction("选中去调色") {
                                            selectGroupForGrading(pickedItems, current: current)
                                        }
                                    }
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                                    ForEach(items) { photo in tile(photo, current[photo.id]) }
                                }
                            }
                        }
                    }
                }.padding(18)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(analyzed) { photo in tile(photo, current[photo.id]) }
                }.padding(18)
            }
        }
        .background(Color(white: 0.15))
    }

    private func groupAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(.horizontal, 9).frame(height: 25)
                .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.10), lineWidth: 1))
        }.buttonStyle(.plain)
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
        let needsEyeReview = criteria.closedEyes && (metrics[photo.id]?.faces.contains { $0.blink == nil } == true)
        let hasIssue = (verdict?.reasons.isEmpty == false) || needsEyeReview

        return VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                LocalPhoto(path: photo.imported.thumbnail, fill: true)
                    .frame(height: 132).frame(maxWidth: .infinity)
                    .background(Color(white: 0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .opacity(pick ? 1.0 : 0.42)
                    .overlay(alignment: .topLeading) {
                        if let group {
                            HStack(spacing: 3) {
                                Image(systemName: "square.stack").font(.system(size: 10, weight: .semibold))
                                Text("\(group + 1)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6.5).frame(height: 21)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .padding(6)
                            .help("连拍第 \(group + 1) 组")
                        }
                    }

                // 精致半透明圆标（告别遮挡人脸的大蓝块）
                Image(systemName: pick ? "checkmark" : "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(pick ? Color(red: 0.20, green: 0.49, blue: 0.75).opacity(0.90) : Color(red: 0.65, green: 0.22, blue: 0.22).opacity(0.88),
                                in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .padding(7)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .onTapGesture { overrides[photo.id] = !pick }
            .help("点击切换入选 / 排除")

            VStack(alignment: .leading, spacing: 4) {
                Text(photo.imported.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(pick ? Color.white.opacity(0.90) : Color(white: 0.56))
                    .lineLimit(1).truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(reasonText(verdict, pick: pick, needsEyeReview: needsEyeReview))
                        .font(.system(size: 11, weight: hasIssue ? .medium : .regular))
                        .foregroundStyle(hasIssue ? Color.orange : Color(white: 0.54))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let group, store.cullGroups.values.filter({ $0 == group }).count > 1 {
                        Button("对比连拍") { compareGroup = group }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ToolAccent.blue.text)
                    }
                }

                if let quality = metrics[photo.id]?.qualityHints?.first {
                    Text(quality).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if criteria.considerExpression, let expression = metrics[photo.id]?.faces.compactMap(\.expression).first,
                   let hint = expression.tags.first {
                    Text(hint + " · 供复核").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let hint = metrics[photo.id]?.cropHint, !hint.isEmpty {
                    Text(hint).font(.caption2).foregroundStyle(ToolAccent.blue.text.opacity(0.85)).lineLimit(1)
                }
                if let faces = verdict?.closedFaces, !faces.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(faces.prefix(4).enumerated()), id: \.offset) { _, face in
                            if let crop = face.crop {
                                LocalPhoto(path: crop).frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }.padding(.top, 2)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(Color(white: 0.185), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(pick ? Color.white.opacity(0.07) : Color(red: 0.72, green: 0.28, blue: 0.28).opacity(0.35), lineWidth: 1)
        )
    }

    private var compareView: some View {
        let items = store.photos.filter { store.cullGroups[$0.id] == compareGroup }.prefix(6)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("连拍对比").font(.headline)
                Spacer()
                Toggle("眼部 100%", isOn: $eyesOnly)
                Button("完成") { compareGroup = nil; eyesOnly = false }.buttonStyle(.borderedProminent)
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
        return needsEyeReview ? "眼部待复核" : "状态良好"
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
