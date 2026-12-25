import SwiftUI
import AppKit
import UniformTypeIdentifiers

@Observable
final class FloatingEditOptions {
    var references: [String] = []
    var imageSize = "1K"
    var transparent = false
    var aspectRatio = "auto"
}


/// 「AI 改图」工具：改哪里（整张／只改选区）→ 想改成什么 → 发给谁 → 生成；下方是这张照片的版本。
struct AIEditPanel: View {
    @Bindable var store: WorkspaceStore
    var compactOptions: FloatingEditOptions? = nil
    private var compact: Bool { compactOptions != nil }
    private var imageSize: String { compactOptions?.imageSize ?? "1K" }
    private var transparent: Bool { compactOptions?.transparent ?? false }
    @State private var showingConsent = false
    @State private var consentPhoto: String?
    @State private var consentSnapshot: EditSnapshot?
    @State private var consentProvider = ""
    @State private var consentModel = ""
    @State private var consentReferences: [String] = []
    @StateObject private var editor = MentionEditorModel()
    @State private var onlySelection = true
    @State private var legacyReferences: [String] = []
    private var referencePaths: [String] {
        get { compactOptions?.references ?? legacyReferences }
        nonmutating set {
            if let compactOptions { compactOptions.references = newValue }
            else { legacyReferences = newValue }
        }
    }
    @State private var showMention = false
    @State private var legacyAspect = "auto"
    private var aspectRatio: String {
        get { compactOptions?.aspectRatio ?? legacyAspect }
        nonmutating set {
            if let compactOptions { compactOptions.aspectRatio = newValue }
            else { legacyAspect = newValue }
        }
    }
    private let ratios = ["1:1", "3:2", "2:3", "4:3", "3:4", "5:4", "4:5", "16:9", "9:16", "21:9"]
    private let ideogramTiers: [(id: String, title: String)] = [
        ("very_low", "Very Low"),
        ("low", "Low"),
        ("medium", "Medium"),
        ("high", "High"),
    ]
    private var ideogramBaseModel: String {
        let name = store.imageModelName
        if name.hasPrefix("ideogram-4-5") { return "ideogram-4-5" }
        return "ideogram-4-6"
    }
    private var ideogramTier: String {
        let name = store.imageModelName
        for tier in ["very_low", "low", "high"] where name.hasSuffix("-" + tier) { return tier }
        return "medium"
    }
    private func setIdeogramTier(_ tier: String) {
        store.imageModels["ideogram"] = tier == "medium" ? ideogramBaseModel : "\(ideogramBaseModel)-\(tier)"
    }
    /// 根据当前照片识别到的区域与标记动态给出建议，避免没有人物时推荐「去掉人物」。
    private var examples: [String] {
        if hasSelection {
            if marks > 0 {
                return ["去掉标记1并补出背景", "把标记1换成暖色木质", "强化标记1的光影质感"]
            }
            return ["去掉选区里的杂物并补出背景", "把选中区域换成更柔和的光线", "优化选中区域的细节质感"]
        }
        guard let regions = store.analysis?.regions else {
            return ["画面整体更通透电影感", "光线柔和一点保留层次", "换成温暖黄昏光线"]
        }
        let hasPerson = (regions["person"]?.available == true) || (regions["face-light"]?.available == true)
        let hasSky = regions["sky"]?.available == true
        let hasWater = regions["water"]?.available == true
        if hasPerson {
            return ["换成雪山背景", "去掉背景路人并补全", "天空换成晚霞", "增加柔和逆光氛围"]
        }
        if hasSky && hasWater {
            return ["天空换成晚霞", "水面增加金色倒影", "加一群海鸥", "画面更通透电影感"]
        }
        if hasSky {
            return ["天空换成晚霞", "增加柔和逆光氛围", "增强云层层次感", "换成清晨薄雾光感"]
        }
        return ["换成温暖黄昏光线", "画面整体更通透", "去掉画面里多余杂物", "增加自然景深感"]
    }
    private var service: ImageService? { store.imageServices.first { $0.id == store.imageService } }
    /// 这个模型能加几张参考图（含原图在内的官方上限；0 表示不给加）
    private var limit: Int {
        service?.id == "ideogram" && onlySelection && hasSelection ? min(3, store.imageReferenceLimit) : store.imageReferenceLimit
    }
    private var referenceOverLimit: Bool { referencePaths.count > limit }
    private var hasSelection: Bool {
        !store.selectionParts.isEmpty || (store.supportsJimengSelection && store.aiAnnotations.contains {
            $0.kind != "text" || !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
    }
    /// 画面上一共标了几处（减去的笔不算，和画布上的编号一致）。
    private var marks: Int { store.selectionParts.filter(\.isNumberedAIMarker).count }
    private var chosenRatio: String? {
        guard aspectRatio != "auto", !onlySelection,
              ["jimeng", "gemini", "mock"].contains(service?.id ?? "") else { return nil }
        return aspectRatio
    }
    private var card: GenerationCard? {
        store.aiEditMessageID.flatMap { id in store.chatMessages.first { $0.id == id }?.generation }
    }

    var body: some View {
        if compact { compactBody }
        else { legacyBody }
    }

    private var legacyBody: some View {
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                section("编辑范围") {
                    // 这一项决定「改整张」还是「只改标出来的那几处」，差得最远，
                    // 所以给足高度，两条路各用一行小字写清楚，别让人猜「参考选区」是什么意思。
                    SegmentedChoice(options: [
                        .init(value: false, title: "整张照片", icon: "photo", detail: "按整张重新画"),
                        .init(value: true, title: "参考标记", icon: "viewfinder", detail: "按标记和批注生成")
                    ], selection: $onlySelection, height: 54, disabled: store.controlsBlocked)
                    if onlySelection && hasSelection && service?.id == "ideogram" {
                        Text("选区将发送给 Ideogram，模型会按选区编辑。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !onlySelection && hasSelection {
                        HStack {
                            Text("当前改整张照片，已有选区不会用于本次生成。")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button("清除选区") { store.clearRepairSelection() }.buttonStyle(.link)
                        }
                    }
                    if onlySelection && !hasSelection && !store.repairEnabled {
                        Button { store.openAISelection() } label: {
                            Label(store.supportsJimengSelection ? "标出要改的位置" : "画选区", systemImage: "plus.viewfinder")
                                .font(.callout.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 5)
                        }.buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.46, green: 0.31, blue: 0.77))
                    } else if onlySelection && hasSelection {
                        HStack {
                            Text("标记 \(marks) 处，选区 \(store.selectionParts.filter { !$0.subtract && !$0.isNumberedAIMarker }.count) 笔，批注 \(store.aiAnnotations.count) 笔。").font(.callout).foregroundStyle(.secondary)
                            if !store.repairEnabled { Button("继续标记") { store.openAISelection() }.buttonStyle(.link) }
                            Button("清除选区") { store.clearRepairSelection() }.buttonStyle(.link)
                        }
                        if store.selectionParts.isEmpty && !store.aiAnnotations.isEmpty {
                            Text("批注用于引导整张图生成，其他位置也可能发生变化。")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if store.supportsJimengSelection && store.selectionParts.contains(where: { $0.point != nil && !$0.subtract }) {
                            Text("点标记由模型判断修改范围，其他位置也可能变化；需要限制范围时可只用圈选或方框。")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if onlySelection && store.repairEnabled && store.selectionForAI {
                        SelectionToolsCard(store: store)
                        Text("在照片上标记后，直接在下方写修改要求并生成。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                section("参考图（可选）", trailing: limit > 0 ? AnyView(
                    Text("最多 \(limit) 张").font(.caption).foregroundStyle(.secondary)
                ) : nil) {
                    if limit == 0 {
                        Text(store.imageModelName.isEmpty ? "先在设置里选择 AI 改图服务和模型，再添加参考图。" : "当前的 \(store.imageModelName) 按官方文档不能附加参考图。如需使用参考图，请在设置中更换模型。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if referencePaths.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("添加参考图，借鉴其中的元素、色彩或风格。")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button("添加参考图…", systemImage: "plus") { addReferences() }
                        }
                    } else {
                        ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(Array(referencePaths.enumerated()), id: \.element) { index, path in
                                Button {
                                    referencePaths.removeAll { $0 == path }
                                } label: {
                                    LocalPhoto(path: path, fill: true).frame(width: 74, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.25)))
                                        .overlay(alignment: .bottomLeading) { figureBadge("图\(index + 2)") }
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                                                .foregroundStyle(.white, .black).padding(3)
                                        }
                                }.buttonStyle(.plain).disabled(editor.hasReferenceMentions)
                                    .help(editor.hasReferenceMentions ? "先从提示词中删除参考图引用，再移除参考图" : "点一下移除这张参考图")
                            }
                            if referencePaths.count < limit {
                                Button { addReferences() } label: {
                                    VStack {
                                        Image(systemName: "plus").font(.system(size: 17))
                                        Text("添加").font(.caption2)
                                    }.frame(width: 74, height: 54)
                                    .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain)
                            }
                        }
                        }.scrollIndicators(.visible)
                        if referenceOverLimit {
                            Text("当前模式最多支持 \(limit) 张参考图，请移除多余的图片。")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        Text("参考图将与照片一起发送给 AI。已添加 \(referencePaths.count)／\(limit) 张。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if editor.hasReferenceMentions {
                            Text("移除参考图前，请先删除提示词中的参考图引用。")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                section("编辑要求") {
                    if !markChips.isEmpty {
                        Text(marks > 1
                             ? "画面标了 \(marks) 处，标记已经放进输入框：接着写就行，比如「标记1 换成木椅，标记2 去掉」。"
                             : "标记已经放进输入框，接着写要改成什么样就行。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !referencePaths.isEmpty {
                        Text("输入 @ 可引用原图或参考图。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout(spacing: 8) {
                        ForEach(examples, id: \.self) { example in
                            Button(example) {
                                if editor.isEmpty { editor.setText(example) }
                                else { editor.view?.appendText("\n" + example) }
                            }.buttonStyle(.plain).font(.callout)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(white: 0.23), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
                if let card, let id = store.aiEditMessageID { GenerationCardView(store: store, messageID: id, card: card) }
                if store.photoVersions.count > 1 {
                    section("这张照片的版本") {
                        ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(store.photoVersions.enumerated()), id: \.offset) { index, version in
                                Button {
                                    store.versionPreview = store.versionPreview == version.path || index == store.photoVersions.count - 1 ? nil : version.path
                                } label: {
                                    VStack(spacing: 4) {
                                        LocalPhoto(path: version.thumb, fill: true).frame(width: 84, height: 56)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(
                                                (store.versionPreview == version.path || (store.versionPreview == nil && index == store.photoVersions.count - 1)) ? Color.white : .clear, lineWidth: 2))
                                        Text(index == store.photoVersions.count - 1 ? "当前" : version.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                        }
                        Text("点一下在照片上临时查看，不会改动；要换回之前的版本用撤销。").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
        }
        Divider()
        VStack(alignment: .leading, spacing: 8) {
                Text("编辑要求").font(.callout.weight(.semibold))
                composer
                if service?.id == "ideogram" {
                    section("画质档位") {
                        HStack(spacing: 6) {
                            ForEach(ideogramTiers, id: \.id) { tier in
                                let active = ideogramTier == tier.id
                                Button { setIdeogramTier(tier.id) } label: {
                                    Text(tier.title)
                                        .font(.callout.weight(active ? .semibold : .regular))
                                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                                        .background(active ? Color.accentColor : Color(white: 0.23), in: RoundedRectangle(cornerRadius: 6))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(store.controlsBlocked)
                            }
                        }
                    }
                }
                section("生成比例") {
                    if onlySelection {
                        Text("参考选区时保持原图比例。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if service?.id == "ideogram" {
                        Text("Ideogram 精确编辑沿用输入照片的比例。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if !["jimeng", "gemini", "mock"].contains(service?.id ?? "") {
                        Text("选择生成服务后可设置比例。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        FlowLayout(spacing: 6) {
                            ForEach(["auto"] + ratios, id: \.self) { ratio in
                                Button { aspectRatio = ratio } label: {
                                    Text(ratio == "auto" ? "自动" : ratio)
                                        .font(.callout.weight(aspectRatio == ratio ? .semibold : .regular))
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(aspectRatio == ratio ? Color.accentColor : Color(white: 0.23), in: RoundedRectangle(cornerRadius: 6))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Button {
                    store.aiAnnotations.removeAll { $0.kind == "text" && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    store.startAIEdit(prompt: editor.text, onlySelection: onlySelection, references: referencePaths, aspectRatio: chosenRatio,
                                      selectionGuidance: store.supportsJimengSelection ? store.aiSelectionGuidance : "coordinates")
                } label: {
                    Text(store.generationTask != nil ? "正在生成…" : "生成").font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(!store.imageServiceReady || store.generationTask != nil || store.controlsBlocked
                              || editor.isEmpty || (onlySelection && !hasSelection) || referenceOverLimit)
                Text("生成后会保留当前画面效果，调整滑块重新归零；撤销可恢复之前的参数。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if store.imageServiceReady && onlySelection && !hasSelection { Text("请先选择编辑区域。") .font(.callout).foregroundStyle(.secondary) }
                else if store.imageServiceReady && editor.isEmpty { Text("请输入编辑要求。") .font(.callout).foregroundStyle(.secondary) }
                Divider().padding(.top, 2)
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("生成服务").font(.caption).foregroundStyle(.secondary)
                        if let service, store.imageServiceReady {
                            Text(service.title).font(.callout)
                            Text(store.imageModelName.isEmpty ? service.defaultModel : store.imageModelName)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        } else {
                            Text("尚未设置").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("设置…") { store.settingsTab = "image" }.buttonStyle(.bordered)
                }

        }.padding(12).background(Color(white: 0.13))
        }
        .onAppear {
            onlySelection = hasSelection
            // 验收截图时用启动参数 -aiRefs 预置参考图；正常使用这里是空的。
            if referencePaths.isEmpty, !store.aiEditReferences.isEmpty { referencePaths = store.aiEditReferences }
            if store.aiAutoPrompt, figures.count > 1 {
                editor.setText("把 ")
                editor.insert(name: figures[1].name, path: figures[1].path)
                editor.view?.appendText(" 的色调，套到 ")
                editor.insert(name: figures[0].name, path: figures[0].path)
                editor.view?.appendText(" 上，保持构图不变")
                let sent = editor.text
                store.status = "验收：提示词 = \(sent)"
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    store.startAIEdit(prompt: sent, onlySelection: false, references: referencePaths)
                }
            }
            if store.aiMentionDemo {
                Task {
                    // 面板刚出现时文本视图可能还没建好，等它就位再塞图片块。
                    for _ in 0..<40 where editor.view == nil {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                    editor.setText("")
                    for figure in figures.prefix(3) { editor.insert(name: figure.name, path: figure.path) }
                    print("debugMention 演示插入 \(min(figures.count, 3)) 个图片块，文字=\(editor.text)")
                    fflush(stdout)
                }
            }
        }
        // 在这一页画出选区就默认只改选区；选区清空则改回整张
        .onChange(of: hasSelection) { _, hasMarks in if hasMarks { onlySelection = true } }
        .onChange(of: onlySelection) { _, selected in
            if selected { store.openAISelection() }
            else { store.repairEnabled = false; store.selectionForAI = false }
        }
        .onChange(of: store.imageService) { _, _ in aspectRatio = "auto" }
        // 从选区页点「完成」回来：等面板铺好再把光标放进输入框。
        .onChange(of: store.focusAIEditor) { _, want in
            guard want else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                editor.focus()
                store.focusAIEditor = false
            }
        }
        .onDisappear { store.versionPreview = nil }
    }


    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. 自然单流画布标记：标题行干净利落，28pt 原生玻璃撤销/重做/清空胶囊
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("画布标记")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.90))
                    if hasSelection {
                        let strokes = store.selectionParts.filter { !$0.subtract && !$0.isNumberedAIMarker }.count
                        let summary = marks > 0 ? "标记 \(marks)" : (strokes > 0 ? "选区 \(strokes)" : "批注 \(store.aiAnnotations.count)")
                        Button {
                            onlySelection.toggle()
                        } label: {
                            HStack(spacing: 4.5) {
                                Circle().fill(onlySelection ? ToolAccent.blue.border : Color(white: 0.55)).frame(width: 5.5, height: 5.5)
                                Text(onlySelection ? "\(summary) · 局部改" : "\(summary) · 改整张")
                                    .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                            }
                            .foregroundStyle(onlySelection ? Color.white : Color(white: 0.74))
                            .padding(.horizontal, 10).frame(height: 26)
                            .appleGlassCapsule(tint: onlySelection ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.48) : nil, interactive: true)
                        }.buttonStyle(.plain).fixedSize().help("点击切换「按标记局部改」或「忽略标记改整张」")
                    }
                    Spacer(minLength: 4)
                    if hasSelection || store.canUndoMarkup || store.canRedoMarkup {
                        HStack(spacing: 2) {
                            Button { store.undoMarkup() } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(store.canUndoMarkup ? Color.white.opacity(0.90) : Color.white.opacity(0.28))
                                    .frame(width: 28, height: 26)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!store.canUndoMarkup)
                            .help("撤销上一步标记（⌘Z）")

                            Button { store.redoMarkup() } label: {
                                Image(systemName: "arrow.uturn.forward")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(store.canRedoMarkup ? Color.white.opacity(0.90) : Color.white.opacity(0.28))
                                    .frame(width: 28, height: 26)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!store.canRedoMarkup)
                            .help("反撤回 / 重做（⇧⌘Z）")

                            if hasSelection {
                                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.5, height: 14).padding(.horizontal, 1)
                                Button {
                                    store.clearAllMarkupWithUndo()
                                    onlySelection = false
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.86))
                                        .frame(width: 28, height: 26)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("清空全部画布标记（⌘Z 可撤销）")
                                .accessibilityLabel("清空全部画布标记")
                            }
                        }
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .appleGlassCapsule()
                        .fixedSize()
                    }
                }

                inlineMarkingTools
            }

            // 2. 参考图画廊
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("参考图（可选 · 输入 @ 引用）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if limit > 0 {
                        Text("\(referencePaths.count)/\(limit)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if limit > 0 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(referencePaths.enumerated()), id: \.element) { index, path in
                                Button {
                                    referencePaths.removeAll { $0 == path }
                                } label: {
                                    LocalPhoto(path: path, fill: true).frame(width: 72, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.18)))
                                        .overlay(alignment: .bottomLeading) { figureBadge("图\(index + 2)") }
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                                                .foregroundStyle(.white, .black).padding(3)
                                        }
                                }.buttonStyle(.plain).disabled(editor.hasReferenceMentions)
                                    .help(editor.hasReferenceMentions ? "先从提示词中删除参考图引用，再移除参考图" : "点一下移除这张参考图")
                            }
                            if referencePaths.count < limit {
                                Button { addReferences() } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                                        Text("添加参考图").font(.caption2)
                                    }
                                    .foregroundStyle(.secondary)
                                    .frame(width: 72, height: 52)
                                    .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.white.opacity(0.16)))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.scrollIndicators(.hidden)
                } else {
                    Text("当前模型不支持附加参考图。").font(.caption).foregroundStyle(.secondary)
                }
            }

            // 3. 宽敞的即梦富文本输入框 + 快捷示例提示词
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("修改要求").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if !markChips.isEmpty {
                        Text("已嵌入输入框，可直接写「标记1…」").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                composer
                FlowLayout(spacing: 7) {
                    ForEach(examples, id: \.self) { example in
                        Button(example) {
                            if editor.isEmpty { editor.setText(example) }
                            else { editor.view?.appendText("\n" + example) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .appleGlassCapsule(interactive: true)
                    }
                }
            }

            if let card, let id = store.aiEditMessageID {
                GenerationCardView(store: store, messageID: id, card: card)
            }
            if referenceOverLimit {
                Text("这个模型最多支持 \(limit) 张参考图。").font(.caption).foregroundStyle(.secondary)
            }

            // 3. 模型、比例与画质设置 + 全宽生成按钮
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    modelMenu
                    if ["gemini", "jimeng", "mock"].contains(service?.id ?? ""), !onlySelection {
                        Menu {
                            Button("原比例") { aspectRatio = "auto" }
                            ForEach(ratios, id: \.self) { ratio in Button(ratio) { aspectRatio = ratio } }
                        } label: {
                            compactMenuChip(aspectRatio == "auto" ? "原比例" : aspectRatio)
                        }
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("生成比例")
                    }
                    if isNanoBanana3 || service?.id == "ideogram" {
                        Menu {
                            if isNanoBanana3 {
                                ForEach(["1K", "2K", "4K"], id: \.self) { size in Button(size) { compactOptions?.imageSize = size } }
                                if !onlySelection {
                                    Divider()
                                    Toggle("透明背景", isOn: Binding(get: { transparent }, set: { compactOptions?.transparent = $0 }))
                                }
                            } else {
                                ForEach(ideogramTiers, id: \.id) { tier in Button(tier.title) { setIdeogramTier(tier.id) } }
                            }
                        } label: {
                            compactMenuChip(isNanoBanana3 ? imageSize : "画质")
                        }
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("生成画质与背景")
                    }
                    Spacer(minLength: 0)
                }

                if store.imageServiceReady {
                    Button {
                        if service?.id == "mock" { submitCompact() }
                        else {
                            consentPhoto = store.currentID
                            consentSnapshot = store.current?.snapshot
                            consentProvider = store.imageService
                            consentModel = store.imageModelName
                            consentReferences = referencePaths
                            showingConsent = true
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if store.generationTask != nil {
                                ProgressView().controlSize(.small).tint(.white)
                                Text("AI 正在生成新版本…")
                            } else {
                                Image(systemName: "sparkles")
                                Text(onlySelection && hasSelection ? "按标记生成新版本" : "生成新版本")
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 36)
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(tint: Color(red: 0.50, green: 0.36, blue: 0.94)))
                    .disabled(store.generationTask != nil || store.controlsBlocked || editor.isEmpty
                              || (onlySelection && !hasSelection) || referenceOverLimit)
                } else {
                    Button {
                        store.settingsTab = "image"
                    } label: {
                        Label("配置 AI 改图服务…", systemImage: "gearshape")
                            .font(.callout.weight(.medium))
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(Color(white: 0.24), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            if isNanoBanana3 && transparent && !onlySelection {
                Text("将输出透明背景 PNG").font(.caption).foregroundStyle(.secondary)
            }

            // 4. 直观生成版本对比画廊
            if store.photoVersions.count > 1 {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("生成版本（原图永不覆盖）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        if let path = store.current?.operations.last?.generated {
                            Button("另存 PNG…") { store.saveLayerPNG(path) }
                                .buttonStyle(.link).font(.caption)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Array(store.photoVersions.enumerated()), id: \.offset) { index, version in
                            let isCurrent = (store.versionPreview == nil && index == store.photoVersions.count - 1) || store.versionPreview == version.path
                            Button {
                                store.versionPreview = index == store.photoVersions.count - 1 ? nil : version.path
                            } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    LocalPhoto(path: version.path, fill: true)
                                        .frame(height: 54).frame(maxWidth: .infinity)
                                        .clipped()
                                    Text(index == store.photoVersions.count - 1 ? "当前" : version.title)
                                        .font(.caption2).lineLimit(1)
                                        .padding(.horizontal, 6).padding(.vertical, 4)
                                }
                                .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 7))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(isCurrent ? ToolAccent.ai.border : .clear, lineWidth: 1.5))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .onAppear {
            onlySelection = hasSelection
            if referencePaths.isEmpty, !store.aiEditReferences.isEmpty { referencePaths = store.aiEditReferences }
            if store.analysis == nil && !store.analysisLoading { store.loadAnalysis() }
        }
        .task {
            for _ in 0..<12 where editor.view == nil {
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
            }
            if editor.text != store.aiDraft { editor.setText(store.aiDraft) }
        }
        .onChange(of: store.aiDraft) { _, text in
            if editor.text != text { editor.setText(text) }
        }
        .onChange(of: store.currentID) { _, _ in
            referencePaths.removeAll(); store.versionPreview = nil; showingConsent = false
            onlySelection = hasSelection
        }
        .onChange(of: hasSelection) { _, marked in if marked { onlySelection = true } }
        .onChange(of: onlySelection) { _, selected in
            if !selected { store.finishAnnotationText(); store.repairEnabled = false }
        }
        .onChange(of: store.imageService) { _, _ in aspectRatio = "auto" }
        .alert("发送照片并生成？", isPresented: $showingConsent) {
            Button("取消", role: .cancel) {}
            Button("发送并生成") {
                guard consentPhoto == store.currentID, consentSnapshot == store.current?.snapshot,
                      consentProvider == store.imageService, consentModel == store.imageModelName,
                      consentReferences == referencePaths else { return }
                submitCompact()
            }
        } message: {
            Text("当前照片、修改要求及所选参考图将发送给\(service?.title ?? "所选服务")。服务可能计费，原始照片不会被覆盖。")
        }
    }

    private func scopeButton(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5))
                Text(title).font(.system(size: 11.5, weight: active ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity).frame(height: 25)
            .foregroundStyle(active ? Color.white : Color(white: 0.64))
            .background(active ? Color(white: 0.24) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? Color.white.opacity(0.10) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// 右栏内嵌的即梦／选区标注工具箱：统一 macOS 26 Liquid Glass 质感；
    /// 点击已选工具可退出绘制态；仅在画笔／圈选等蒙版选区工具下显示「加选／擦除」。
    private var inlineMarkingTools: some View {
        let isAnnotationTool = store.supportsJimengSelection && ["ink", "arrow", "text"].contains(store.repairTool)
        let isMaskSelectionTool = ["brush", "lasso", "object", "box"].contains(store.repairTool)
        let hasSelectedCanvasItem = store.selectedMarkIndex != nil || store.activeAnnotationIndex != nil

        return VStack(alignment: .leading, spacing: 9) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: store.supportsJimengSelection ? 3 : 2), spacing: 6) {
                ForEach(compactQuickTools) { tool in
                    let active = store.repairEnabled && store.selectionForAI && store.repairTool == tool.id
                    Button {
                        if active {
                            store.finishAnnotationText()
                            store.repairEnabled = false
                        } else {
                            onlySelection = true
                            store.openAISelection()
                            store.repairTool = tool.id
                            if tool.id == "mark" { store.selectionSubtract = false }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tool.icon).font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            Text(tool.title).font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.80))
                        .background(
                            active
                                ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.62)
                                : Color.white.opacity(0.055),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(active ? Color.white.opacity(0.28) : Color.white.opacity(0.08), lineWidth: 0.7)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(active ? "再次点击退出「\(tool.title)」" : tool.tip)
                }
            }

            if store.repairEnabled && isAnnotationTool {
                HStack(spacing: 8) {
                    Text("批注色").font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.65))
                    ForEach(["red", "yellow", "green", "blue", "white"], id: \.self) { color in
                        let tint: Color = ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][color] ?? .white
                        Button { store.changeAnnotationColor(color) } label: {
                            Circle().fill(tint).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.white, lineWidth: store.annotationColor == color ? 2 : 0))
                        }.buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    if hasSelectedCanvasItem { deleteSelectedPill }
                }
            } else if store.repairEnabled && isMaskSelectionTool {
                if store.repairTool == "brush" {
                    HStack(spacing: 8) {
                        Text("笔刷").font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.65)).frame(width: 30, alignment: .leading)
                        ProSliderTrack(value: $store.brushSize, range: 0.005...0.08, title: "笔刷", reset: 0.025, onEnd: {})
                        Text("\(Int(store.brushSize * 1000))").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                    }
                }
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        Button { store.selectionSubtract = false } label: {
                            Label("加选", systemImage: "plus").font(.system(size: 11.5, weight: !store.selectionSubtract ? .semibold : .medium))
                                .padding(.horizontal, 10).frame(height: 24)
                                .foregroundStyle(!store.selectionSubtract ? Color.white : Color.white.opacity(0.68))
                                .background(!store.selectionSubtract ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.65) : Color.clear, in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).help("向当前选区添加范围")
                        Button { store.selectionSubtract = true } label: {
                            Label("擦除", systemImage: "minus").font(.system(size: 11.5, weight: store.selectionSubtract ? .semibold : .medium))
                                .padding(.horizontal, 10).frame(height: 24)
                                .foregroundStyle(store.selectionSubtract ? Color.white : Color.white.opacity(0.68))
                                .background(store.selectionSubtract ? Color.orange.opacity(0.72) : Color.clear, in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).help("从已有选区中擦除范围（按住 ⌥ 也可临时切换）")
                    }
                    .padding(2)
                    .appleGlassCapsule()
                    Spacer(minLength: 0)
                    if hasSelectedCanvasItem { deleteSelectedPill }
                }
            } else if hasSelectedCanvasItem {
                HStack(spacing: 8) {
                    Text("已选中画布标记 · 可拖动位置").font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.76))
                    Spacer(minLength: 0)
                    deleteSelectedPill
                }
            }

            Text(markingHintText)
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.54))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .appleGlassCard(cornerRadius: 14)
    }

    private var deleteSelectedPill: some View {
        Button {
            if store.selectedMarkIndex != nil { store.deleteSelectedMark() }
            else if store.activeAnnotationIndex != nil { store.deleteActiveAnnotationText() }
        } label: {
            Label("删除所选", systemImage: "trash")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 11).frame(height: 25)
                .background(Color(red: 0.82, green: 0.21, blue: 0.21), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("删除当前选中的标记或批注（快捷键 Delete）")
    }

    private var markingHintText: String {
        if !store.repairEnabled {
            if hasSelection {
                return "点击画布对象可选中拖动，按 Delete 或右键删除；点上方工具继续标"
            }
            return "可选 · 不标则直接改整张；点上方工具开始标注，再点一次退出"
        }
        return compactQuickTools.first(where: { $0.id == store.repairTool })?.tip ?? ""
    }

    private struct QuickTool: Identifiable {
        let id: String
        let title: String
        let icon: String
        let tip: String
    }

    private var compactQuickTools: [QuickTool] {
        if store.supportsJimengSelection {
            return [
                QuickTool(id: "mark", title: "标记", icon: "plus.viewfinder", tip: "点一下标出物件，拖一下框出区域，自动编号为「标记1」"),
                QuickTool(id: "brush", title: "画笔", icon: "paintbrush.pointed.fill", tip: "涂抹要改的位置"),
                QuickTool(id: "lasso", title: "圈选", icon: "lasso", tip: "沿边缘圈一圈，松手闭合"),
                QuickTool(id: "ink", title: "涂画", icon: "pencil.tip", tip: "画线示意修改方向"),
                QuickTool(id: "arrow", title: "箭头", icon: "arrow.up.right", tip: "拖出箭头指出修改位置"),
                QuickTool(id: "text", title: "文字", icon: "character.textbox", tip: "双击画面写批注文字"),
            ]
        }
        return [
            QuickTool(id: "box", title: "方框", icon: "rectangle.dashed", tip: "拖出方框限定修改区域"),
            QuickTool(id: "brush", title: "画笔", icon: "paintbrush.pointed.fill", tip: "涂抹要改的位置"),
            QuickTool(id: "lasso", title: "套索", icon: "lasso", tip: "沿外沿圈选区域"),
            QuickTool(id: "object", title: "点选", icon: "hand.point.up.left.fill", tip: "点一下自动选中物体轮廓"),
        ]
    }

    private var compactTools: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(compactQuickTools) { tool in
                    let active = store.repairEnabled && store.selectionForAI && store.repairTool == tool.id
                    Button {
                        if active {
                            store.endFloatingSelection()
                        } else {
                            store.beginFloatingSelection()
                            store.repairTool = tool.id
                            if hasSelection { onlySelection = true }
                        }
                    } label: {
                        VStack(spacing: 2.5) {
                            Image(systemName: tool.icon).font(.system(size: 11.5, weight: .medium))
                            Text(tool.title).font(.system(size: 11, weight: active ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .foregroundStyle(active ? Color.white : Color(white: 0.78))
                        .background(active ? Color(red: 0.18, green: 0.42, blue: 0.57) : Color(white: 0.20), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? ToolAccent.blue.border.opacity(0.6) : Color.white.opacity(0.06)))
                    }.buttonStyle(.plain).help(tool.tip)
                }
            }
            HStack(spacing: 6) {
                if hasSelection {
                    Button {
                        onlySelection.toggle()
                    } label: {
                        Text(onlySelection ? (isNanoBanana3 ? "仅改标记" : "按标记改") : "改整张")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(onlySelection ? Color(red: 0.18, green: 0.42, blue: 0.57).opacity(0.55) : Color(white: 0.22), in: Capsule())
                    }.buttonStyle(.plain).help("点击切换「按标记改」或「改整张照片」")
                    Button {
                        store.clearRepairSelection()
                        store.clearAnnotations()
                        onlySelection = false
                    } label: {
                        Image(systemName: "trash").font(.caption)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help("清除全部标记与批注")
                } else {
                    Text(store.supportsJimengSelection ? "直接点照片即可标记" : "框选或直接写要求")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { addReferences() } label: { Label("参考图", systemImage: "plus") }
                    .disabled(referencePaths.count >= limit)
                if store.photoVersions.count > 1 {
                    Menu("版本") {
                        if let path = store.current?.operations.last?.generated {
                            Button("另存当前生成原件为 PNG…") { store.saveLayerPNG(path) }
                            Divider()
                        }
                        ForEach(Array(store.photoVersions.enumerated()), id: \.offset) { index, version in
                            Button(index == store.photoVersions.count - 1 ? "当前" : version.title) {
                                store.versionPreview = index == store.photoVersions.count - 1 ? nil : version.path
                            }
                        }
                    }.fixedSize().help("临时查看生成版本")
                }
            }.controlSize(.small)
        }
        .disabled(store.controlsBlocked || store.generationTask != nil)
    }

    @ViewBuilder
    private var compactInlineToolExtras: some View {
        if store.supportsJimengSelection && ["ink", "arrow", "text"].contains(store.repairTool) {
            HStack(spacing: 7) {
                Text("颜色").font(.caption2).foregroundStyle(.secondary)
                ForEach(["red", "yellow", "green", "blue", "white"], id: \.self) { color in
                    let tint: Color = ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][color] ?? .white
                    Button { store.changeAnnotationColor(color) } label: {
                        Circle().fill(tint).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white, lineWidth: store.annotationColor == color ? 1.8 : 0))
                    }.buttonStyle(.plain)
                }
                Spacer()
                if !store.aiAnnotations.isEmpty {
                    Button("撤销") { store.undo() }.buttonStyle(.link).font(.caption2)
                        .disabled(!store.canUndo && store.editingAnnotationIndex == nil)
                }
            }
        } else if store.repairTool == "brush" {
            HStack(spacing: 8) {
                Text("笔刷").font(.caption2).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
                ProSliderTrack(value: $store.brushSize, range: 0.005...0.08, title: "笔刷", reset: 0.025, onEnd: {})
                Text("\(Int(store.brushSize * 1000))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
            }
        }
    }

    private func compactMenuChip(_ title: String, maxWidth: CGFloat? = nil) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(1)
                .frame(maxWidth: maxWidth, alignment: .leading)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .appleGlassCapsule(interactive: true)
        .contentShape(Capsule())
    }

    private var modelMenu: some View {
        Menu {
            ForEach(store.imageServices) { candidate in
                Menu(candidate.title) {
                    let models = Array(Set([candidate.defaultModel] + candidate.models)).sorted()
                    ForEach(models, id: \.self) { model in
                        Button(model) {
                            store.imageService = candidate.id
                            store.imageModels[candidate.id] = model
                        }
                    }
                }
            }
            Button("设置生成服务…") { store.settingsTab = "image" }
        } label: {
            compactMenuChip(isNanoBanana3 ? "Nano Banana 3" : service?.title ?? "模型", maxWidth: 112)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(store.imageModelName)
        .disabled(store.generationTask != nil)
    }

    private var isNanoBanana3: Bool {
        service?.id == "gemini" && store.imageModelName == "gemini-nano-banana-3"
    }

    private func submitCompact() {
        guard store.imageServiceReady, store.current != nil, store.generationTask == nil,
              !store.controlsBlocked, !editor.isEmpty, !referenceOverLimit, !onlySelection || hasSelection else { return }
        store.aiAnnotations.removeAll { $0.kind == "text" && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        store.endFloatingSelection()
        store.startAIEdit(prompt: editor.text, onlySelection: onlySelection, references: referencePaths,
                          aspectRatio: chosenRatio,
                          selectionGuidance: store.supportsJimengSelection ? store.aiSelectionGuidance : "coordinates",
                          imageSize: isNanoBanana3 ? imageSize : "1K",
                          background: isNanoBanana3 && transparent && !onlySelection ? "transparent" : "auto")
    }

    private func section<Content: View>(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(title).font(.headline); Spacer(); trailing }
            content()
        }
    }

    /// 选参考图：跟照片一起发给 AI（姿势、风格、物品）。张数上限按服务商官方文档，超出的不再添加。
    private func addReferences() {
        let room = limit - referencePaths.count
        guard room > 0 else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = "选择参考图，还可添加 \(room) 张"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = url.path
            if !referencePaths.contains(path) { referencePaths.append(path) }
        }
        if referencePaths.count > limit {
            referencePaths = Array(referencePaths.prefix(limit))
            store.status = "\(store.imageModelName) 最多 \(limit) 张参考图，多选的部分没有加上"
        }
    }

    /// 输入框：默认只有占位提示；打了 @ 才在框内展开可引用的图片，选完以图片块的形式嵌进文字。
    /// 画面上标过的位置也以小块留在框里（跟即梦一样），光标能停在它前后，退格能删。
    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            MentionEditor(model: editor,
                          placeholder: "例如：把背景换成雪山，保留人物和构图",
                          marks: promptMarks,
                          onMention: { if !figures.isEmpty { showMention = true } },
                          onTyping: {
                              if showMention { showMention = false }
                              if compact { store.aiDraft = editor.text }
                          })
                .frame(height: showMention ? 112 : 98)
            if showMention { mentionList }
        }
        .padding(12)
        .appleGlassCard(cornerRadius: 14, tintOpacity: showMention ? 0.08 : 0.045)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
            showMention ? Color(red: 0.66, green: 0.48, blue: 1.0).opacity(0.65) : Color.clear,
            lineWidth: 1))
    }

    /// 画面上的编号标记：自动以「小图 + 标记N」留在输入框里，点一下先看全景、再放大到那一块。
    private var promptMarks: [PromptMark] {
        guard store.supportsJimengSelection, let photo = store.current else { return [] }
        let source = photo.previewPath ?? photo.imported.path
        let points = store.selectionParts.filter(\.isNumberedAIMarker)
        return points.indices.map { index in
            let box = points[index].bounds
            return PromptMark(title: "标记\(index + 1)", number: index + 1,
                              thumbPath: box.flatMap { MarkThumbnail.path(photoPath: source, box: $0) },
                              previewPath: box.flatMap { MarkThumbnail.preview(photoPath: source, box: $0, number: index + 1, isPoint: points[index].point != nil) },
                              overviewPath: box.flatMap { MarkThumbnail.overview(photoPath: source, box: $0, number: index + 1, isPoint: points[index].point != nil) },
                              zoomBox: box.map { MarkThumbnail.zoomBounds($0, isPoint: points[index].point != nil) })
        }
    }

    private var markChips: [PromptMark] { promptMarks }

    /// 缩略图上的编号角标：实底黑底白字，图再小也能看清是第几张。
    private func figureBadge(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Color.black.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 0.6))
            .padding(3)
    }

    /// @ 之后在输入框里展开的候选列表：图片 + 编号 + 是原图还是参考图。
    private var mentionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("选择要引用的图片").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("收起") { showMention = false }.buttonStyle(.link).font(.caption)
            }.padding(.horizontal, 2).padding(.bottom, 4)
            Divider().overlay(Color.white.opacity(0.08))
            ForEach(Array(figures.enumerated()), id: \.offset) { index, figure in
                Button { choose(figure.name) } label: {
                    HStack(spacing: 8) {
                        LocalPhoto(path: figure.path, fill: true).frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text(figure.name).font(.callout)
                        Text(index == 0 ? "原图" : "参考图").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 2).padding(.vertical, 4)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider().overlay(Color.white.opacity(0.06))
            }
        }
    }

    private var figures: [(name: String, path: String)] {
        var out: [(name: String, path: String)] = []
        if let photo = store.current { out.append(("图1", photo.imported.path)) }
        for (index, path) in referencePaths.enumerated() { out.append(("图\(index + 2)", path)) }
        return out
    }


    /// 选 @ 列表里的某一项：把刚打的 @ 换成图片块，文字里也就跟着显示成图片了。
    private func choose(_ name: String) {
        showMention = false
        editor.view?.deleteTrailingAtSign()
        let path = figures.first { $0.name == name }?.path
        editor.insert(name: name, path: path)
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.callout).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(value).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
