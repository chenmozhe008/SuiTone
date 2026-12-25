import SwiftUI

struct AssistantPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var showingVisionConsent = false
    @State private var savingStyleName = ""
    @State private var showingSaveStyle = false
    @State private var showingSuggestionsPopover = false
    @State private var expandedHistoryVariants: Set<UUID> = []
    @State private var showInlineParams = false
    @State private var hoveringClear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if layerName == nil {
                HStack(spacing: 8) {
                    Menu {
                        Button("打开对话设置…") { store.settingsTab = "chat" }
                        if store.currentProvider?.available ?? false {
                            Button(store.visionEnabled ? "照片发送与复看…" : "允许 AI 看图…") {
                                showingVisionConsent = true
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(store.assistantReady ? Color.green : Color.orange)
                                .frame(width: 6.5, height: 6.5)
                            Text(store.currentProvider?.title ?? "选择对话服务")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color(white: 0.62))
                        }
                        .padding(.horizontal, 11).frame(height: 28)
                        .appleGlassCapsule(interactive: true)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(engineSummary)
                    .disabled(store.chatting)
                    Spacer(minLength: 8)
                    if !store.chatMessages.isEmpty {
                        Button { store.requestClearCurrentChat() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "eraser").font(.system(size: 11.5, weight: .medium))
                                Text("清空对话").font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(hoveringClear ? Color.white : Color(white: 0.66))
                            .padding(.horizontal, 9).frame(height: 28)
                            .background(hoveringClear ? Color.white.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .onHover { hoveringClear = $0 }
                        .disabled(store.chatting)
                        .help("清空当前图集的对话记录，不撤销已应用的调色")
                    }
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }
            AppleHairline()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if layerName == nil && store.chatMessages.isEmpty && !store.suggestions.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("推荐调整").font(.callout.weight(.semibold))
                                Text(store.suggestionSource == "ai" ? "根据照片由 AI 推荐" : "根据当前画面亮度和题材推荐")
                                    .font(.caption).foregroundStyle(.secondary)
                                FlowLayout(spacing: 8) {
                                    ForEach(store.suggestions) { card in
                                        Button { store.applySuggestion(card) } label: {
                                            Text(card.title)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(Color.white.opacity(0.92))
                                                .padding(.horizontal, 13).padding(.vertical, 7)
                                                .appleGlassCapsule(interactive: true)
                                        }.buttonStyle(.plain).disabled(store.controlsBlocked || store.chatting)
                                            .help("点一下直接调整" + store.scopeLabel)
                                    }
                                }
                            }
                        }
                        if store.chatMessages.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(layerName == nil ? "描述你需要的调整" : "描述要对这一层做的调整").font(.callout)
                                Text(layerName == nil ? "说一句你的修图要求。调整结果可就地微调、对比和撤销。" : "只调整当前图层，不会改变背景或其他图层。")
                                    .font(.callout).foregroundStyle(.secondary).lineSpacing(4)
                            }.padding(.top, 4)
                        }
                        ForEach(store.chatMessages) { message in
                            let isLatestAssistant = message.role == "assistant" && message.id == store.chatMessages.last(where: { $0.role == "assistant" })?.id
                            messageBubble(message, isLatestAssistant: isLatestAssistant)
                                .id(message.id)
                        }
                        if store.chatting {
                            HStack { ProgressView().controlSize(.small); Text(store.assistantPhase).font(.callout).foregroundStyle(.secondary) }
                                .id("thinking")
                        }
                        Color.clear.frame(height: 1).id("chat-bottom")
                    }.padding(14)
                }
                .onAppear {
                    if !store.chatMessages.isEmpty {
                        DispatchQueue.main.async { proxy.scrollTo("chat-bottom", anchor: .bottom) }
                    }
                }
                .onChange(of: store.chatMessages.count) { _, _ in
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
                .onChange(of: store.currentID) { _, _ in
                    if !store.chatMessages.isEmpty {
                        DispatchQueue.main.async { proxy.scrollTo("chat-bottom", anchor: .bottom) }
                    }
                }
                .onChange(of: store.chatting) { _, running in if running { proxy.scrollTo("thinking", anchor: .bottom) } }
            }
            VStack(alignment: .leading, spacing: 8) {
                if layerName == nil && !store.floatingEditOpen && store.validRepairSelection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已选择当前照片中的区域").font(.callout).foregroundStyle(.secondary)
                        FlowLayout(spacing: 8) {
                            Button("调整选区") { store.editSelectedRegion() }.disabled(store.chatting || store.controlsBlocked)
                            Button("移除所选") { store.inspectorTab = "repair" }.disabled(store.chatting || store.controlsBlocked)
                            Button("取消选区") { store.clearRepairSelection() }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if layerName == nil && !store.references.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                ForEach(store.references) { reference in
                                    LocalPhoto(path: reference.thumbnail, fill: true).frame(width: 52, height: 36)
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .overlay(alignment: .topTrailing) { RemoveReferenceButton(store: store, id: reference.id) }
                                        .help("参考图：" + reference.name)
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                    ChatInputField(text: $store.chatDraft, placeholder: layerName == nil ? "说一句修图要求…" : "例如：这一层亮一点…",
                                   onSubmit: { if canSend { store.sendChat() } })
                        .frame(minHeight: 44, maxHeight: 120).accessibilityLabel("修图对话输入")
                    HStack(spacing: 10) {
                        if layerName == nil {
                            if !store.chatMessages.isEmpty && !store.suggestions.isEmpty {
                                Button { showingSuggestionsPopover.toggle() } label: {
                                    Label("灵感", systemImage: "bolt.fill")
                                }.buttonStyle(.plain).foregroundStyle(.secondary)
                                    .help("查看根据当前照片推荐的快捷调整")
                                    .popover(isPresented: $showingSuggestionsPopover, arrowEdge: .top) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text("推荐调整").font(.callout.weight(.semibold))
                                            FlowLayout(spacing: 6) {
                                                ForEach(store.suggestions) { card in
                                                    Button {
                                                        showingSuggestionsPopover = false
                                                        store.applySuggestion(card)
                                                    } label: {
                                                        Text(card.title).font(.callout)
                                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                                            .background(Color(white: 0.24), in: RoundedRectangle(cornerRadius: 7))
                                                    }.buttonStyle(.plain)
                                                }
                                            }
                                        }.padding(12).frame(width: 260)
                                    }
                            }
                            Button { store.chooseImport(reference: true) } label: {
                                Label(store.references.isEmpty ? "参考图" : "参考图 \(store.references.count)", systemImage: "photo.badge.plus")
                            }.buttonStyle(.plain).foregroundStyle(.secondary).help("添加一张参考图，说“照参考图调”")
                        }
                        Text(layerName.map { "仅作用于 \($0)" } ?? ((usesLocalTone ? "本机 · " : "") + "作用于\(store.scopeLabel)"))
                            .foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        if store.chatting {
                            Button { store.cancelChat() } label: {
                                Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                                    .frame(width: 28, height: 28).background(Color(white: 0.85), in: Circle()).foregroundStyle(.black)
                            }.buttonStyle(.plain).help("停止")
                        } else {
                            Button { store.sendChat() } label: {
                                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                                    .frame(width: 28, height: 28)
                                    .background(canSend ? Color(white: 0.92) : Color(white: 0.35), in: Circle())
                                    .foregroundStyle(canSend ? .black : Color(white: 0.6))
                            }.buttonStyle(.plain).disabled(!canSend).help("发送（回车）")
                        }
                    }.font(.callout)
                }.padding(.horizontal, 14).padding(.vertical, 11)
                    .appleGlassCard(cornerRadius: 18, tintOpacity: 0.065)
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
                Text("回车发送，Shift＋回车换行").font(.caption).foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            }.padding(.horizontal, 14).padding(.vertical, 12)
        }
        .onChange(of: store.assistantProvider) { _, provider in
            store.loadAPIKey()
            if store.usesAPI && !store.assistantReady { store.settingsTab = "chat" }
        }
        .task(id: "\(store.currentAlbumID ?? "")|\(store.current?.assetID ?? "")|\(store.assistantProvider)|\(store.visionEnabled)|\(layerName ?? "")|\(store.assistantReady)|\(store.apiCredentials?.model ?? "")") {
            if layerName == nil, let assetID = store.current?.assetID { await store.loadSuggestions(for: assetID) }
            else { store.suggestions = [] }
        }
        .sheet(isPresented: $showingVisionConsent) {
            VisionConsentSheet(destination: visionDestination, extended: store.extendedVisionReviewEnabled) { extended in
                store.visionConsents.insert(store.assistantProvider)
                if extended { store.extendedVisionReviews.insert(store.assistantProvider) }
                else { store.extendedVisionReviews.remove(store.assistantProvider) }
                showingVisionConsent = false
            } cancel: {
                showingVisionConsent = false
            }.preferredColorScheme(.dark)
        }
        .alert("存为我的风格", isPresented: $showingSaveStyle) {
            TextField("给这套色调起个名字", text: $savingStyleName)
            Button("取消", role: .cancel) {}
            Button("保存") { store.saveMyStyle(named: savingStyleName) }
        } message: {
            Text("保存后会出现在「调整 › 我的风格」里，以后可以一键套用到其他照片。")
        }

    }

    private var layerName: String? { store.scopedLayer?.name }

    private var canSend: Bool {
        store.canSendChat(store.chatDraft)
    }

    private var usesLocalTone: Bool {
        store.localToneCommands(for: store.chatDraft) != nil
    }

    @ViewBuilder
    private func messageBubble(_ message: ChatMessage, isLatestAssistant: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message.role == "user" ? "你" : "修图助手")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            FormattedReplyText(text: message.wasUndone ? "这次调整已撤销。" : message.text)
            if layerName == nil {
                if isLatestAssistant && message.role == "assistant" && message.changeID == nil && !message.wasUndone
                    && (message.text.contains("改图") || message.text.contains("分层")) {
                    let isLayerMsg = message.text.contains("分层")
                    Button {
                        store.floatingEditLayers = isLayerMsg
                        store.inspectorTab = "aiedit"
                    } label: {
                        Label(isLayerMsg ? "打开分层画布 ›" : "打开宽敞改图区 ›", systemImage: isLayerMsg ? "square.3.layers.3d" : "sparkle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(ToolAccent.ai.fill, in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(.white)
                    }.buttonStyle(.plain)
                }
                if let card = message.generation, !message.wasUndone {
                    GenerationCardView(store: store, messageID: message.id, card: card)
                }
                if let batch = message.batchTone, !message.wasUndone {
                    BatchToneCardView(store: store, messageID: message.id, card: batch)
                }
                if !message.variants.isEmpty {
                    if isLatestAssistant || expandedHistoryVariants.contains(message.id) {
                        variantGrid(message)
                    } else {
                        Button {
                            expandedHistoryVariants.insert(message.id)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "square.grid.2x2")
                                Text("历史候选方案（\(message.variants.count) 个）· 展开")
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
                if message.affectedPhotos.count > 1 && !message.wasUndone {
                    Label("已同步调整 \(message.affectedPhotos.count) 张照片", systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                bubbleFooter(message, isLatestAssistant: isLatestAssistant)
                if isLatestAssistant && message.changeID != nil && !message.wasUndone && store.current != nil {
                    latestGradingControls
                    let controls = store.toneControls(for: message)
                    let showPortrait = store.canEditPortrait && store.portraitChange(for: message)
                    let localReg = store.localChangeRegion(for: message)
                    if showPortrait || localReg != nil || !controls.isEmpty {
                        FlowLayout(spacing: 6) {
                            if showPortrait {
                                Button("精调人像", systemImage: "face.smiling") { store.openPortraitControls() }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .disabled(store.toneControlsBlocked || store.chatting)
                                    .accessibilityIdentifier("portrait-controls-handoff")
                            }
                            if let region = localReg {
                                Button("精调" + RegionNames.title(region), systemImage: "slider.horizontal.3") {
                                    store.openAssistantLocalControls(region)
                                }.buttonStyle(.bordered).controlSize(.small)
                                    .disabled(store.toneControlsBlocked || store.chatting)
                            }
                            ForEach(controls.prefix(2)) { control in
                                Button(control.title + " ›", systemImage: control.icon) { store.openToneControl(control) }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .disabled(store.toneControlsBlocked || store.chatting)
                                    .accessibilityIdentifier("tone-control-" + control.rawValue)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(white: message.role == "user" ? 0.23 : 0.17), in: RoundedRectangle(cornerRadius: 10))
    }

    private func variantGrid(_ message: ChatMessage) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(message.variants) { variant in
                let isSelected = message.selectedVariantID == variant.id && !message.wasUndone
                variantCard(variant, isSelected: isSelected)
            }
        }
    }

    private func variantCard(_ variant: VariantPreview, isSelected: Bool) -> some View {
        Button { store.applyVariant(variant, checkBatch: true) } label: {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    LocalPhoto(path: variant.preview, fill: true)
                        .frame(height: 100).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    if isSelected {
                        Text("当前")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(ToolAccent.blue.fill, in: Capsule())
                            .padding(5)
                    }
                }
                Text(variant.title)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(2)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: isSelected ? 0.24 : 0.14), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? ToolAccent.blue.border : Color(white: 0.26), lineWidth: isSelected ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(store.chatting || store.toneControlsBlocked)
            .help("点击在大画布预览并应用此方案，可原地切换对比")
    }

    @ViewBuilder
    private func bubbleFooter(_ message: ChatMessage, isLatestAssistant: Bool) -> some View {
        if (message.changeID != nil && !message.wasUndone) || !message.notes.isEmpty {
            if let changeID = message.changeID, !message.wasUndone {
                let canUndoThis = !store.chatting && !store.undoBlocked && store.undoChanges.last?.id == changeID
                HStack(spacing: 8) {
                    Button { store.undoAssistantChange(changeID) } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Color(white: 0.23), in: Capsule())
                            .foregroundStyle(canUndoThis ? Color.primary : Color.secondary)
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(!canUndoThis)
                        .help(canUndoThis ? "撤销这次调整" : "请先撤销之后的操作")
                    if isLatestAssistant, let photo = store.current {
                        Button {
                            savingStyleName = ""
                            showingSaveStyle = true
                        } label: {
                            Label("存为风格", systemImage: "bookmark")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Color(white: 0.23), in: Capsule())
                                .foregroundStyle(.secondary)
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).disabled(store.chatting || store.controlsBlocked)
                            .help("把这次 AI 调出的色调存进「我的风格」，以后一键复用")
                        let otherCount = store.included.filter { $0.id != photo.id && !$0.isMissing }.count
                        if otherCount > 0 {
                            Button { store.proposeBatchToneSync(from: photo, scope: .similar) } label: {
                                Label("同步相近场景", systemImage: "square.on.square")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Color(white: 0.23), in: Capsule())
                                    .foregroundStyle(.secondary)
                                    .contentShape(Capsule())
                            }.buttonStyle(.plain).disabled(store.chatting || store.controlsBlocked)
                                .help("检查其余 \(otherCount) 张，优先同步相近场景并分别校正曝光")
                        }
                    }
                    Spacer(minLength: 4)
                }
            }
            if !message.notes.isEmpty {
                ExpandableNotesRow(notes: message.notes)
            }
        }
    }

    private var latestGradingControls: some View {
        let displayedStrength = store.current?.parameters.effectStrength ?? 1.0
        let activeParams = activeInlineParameters
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("效果强度").font(.system(size: 11.5)).foregroundStyle(Color(white: 0.72)).frame(width: 50, alignment: .leading)
                    ProSliderTrack(value: Binding(
                        get: { displayedStrength },
                        set: { value in
                            store.beginEditing("效果强度")
                            store.update { $0.effectStrength = value }
                        }
                    ), range: 0...1, title: "效果强度", reset: 1.0, onEnd: store.finishEditing)
                        .disabled(store.chatting || store.toneControlsBlocked)
                    Text("\(Int(round(displayedStrength * 100)))%")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                }
                if !activeParams.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { showInlineParams.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showInlineParams ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(showInlineParams ? "收起细分滑块" : "微调细分参数（\(activeParams.count) 项）")
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(Color(white: 0.58))
                        .padding(.top, 2)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if showInlineParams {
                        ForEach(activeParams, id: \.title) { spec in
                            inlineParamSlider(spec)
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(white: 0.125), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.06), lineWidth: 1))
            FlowLayout(spacing: 6) {
                ForEach(["再浓郁一点", "收轻一半", "换 3 个不同方向"], id: \.self) { pill in
                    Button { store.sendQuickFollowup(pill) } label: {
                        Text(pill).font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Color(white: 0.21), in: Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(!store.canSendChat(pill))
                }
            }
        }
    }

    private struct InlineParamSpec {
        let title: String
        let path: WritableKeyPath<AdjustmentParameters, Double>
        let range: ClosedRange<Double>
        let neutral: Double
        let format: (Double) -> String
    }

    /// 自动挑出当前照片被 AI 改动过的最多 4 项关键参数，直接在对话气泡里就地微调。
    private var activeInlineParameters: [InlineParamSpec] {
        guard let p = store.current?.parameters else { return [] }
        let candidates: [InlineParamSpec] = [
            .init(title: "曝光", path: \.exposure, range: -3...3, neutral: 0, format: { String(format: "%+.1f", $0) }),
            .init(title: "对比", path: \.contrast, range: 0...2, neutral: 0, format: { String(format: "%.0f", $0 * 100) }),
            .init(title: "高光", path: \.highlights, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "阴影", path: \.shadows, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "色温", path: \.temperature, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "色调", path: \.tint, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "自然饱和", path: \.vibrance, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "饱和", path: \.saturation, range: 0...2, neutral: 1, format: { String(format: "%+.0f", ($0 - 1) * 100) }),
            .init(title: "色彩密度", path: \.colorDensity, range: 0...1, neutral: 0, format: { String(format: "%.0f%%", $0 * 100) }),
            .init(title: "高光柔化", path: \.highlightRollOff, range: 0...1, neutral: 0, format: { String(format: "%.0f%%", $0 * 100) }),
            .init(title: "清晰度", path: \.clarity, range: -1...1, neutral: 0, format: { String(format: "%+.0f", $0 * 100) }),
            .init(title: "去雾", path: \.dehazeAmt, range: 0...1, neutral: 0, format: { String(format: "%.0f", $0 * 100) }),
        ]
        return Array(candidates.filter { abs(p[keyPath: $0.path] - $0.neutral) > 0.015 }.prefix(4))
    }

    private func inlineParamSlider(_ spec: InlineParamSpec) -> some View {
        let value = store.current?.parameters[keyPath: spec.path] ?? spec.neutral
        return HStack(spacing: 8) {
            Text(spec.title).font(.system(size: 11.5)).foregroundStyle(Color(white: 0.72))
                .frame(width: 50, alignment: .leading).lineLimit(1)
                .onTapGesture(count: 2) {
                    store.beginEditing(spec.title)
                    store.update { $0[keyPath: spec.path] = spec.neutral }
                    store.finishEditing()
                }
                .help("双击复位「\(spec.title)」")
            ProSliderTrack(value: Binding(
                get: { store.current?.parameters[keyPath: spec.path] ?? spec.neutral },
                set: { newValue in
                    store.beginEditing(spec.title)
                    store.update { $0[keyPath: spec.path] = newValue }
                }
            ), range: spec.range, title: spec.title, reset: spec.neutral, onEnd: store.finishEditing)
                .disabled(store.chatting || store.toneControlsBlocked)
            Text(spec.format(value))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
        }
    }

    private var engineSummary: String {
        guard let provider = store.currentProvider else { return "还没选对话服务" }
        guard provider.available else { return provider.title + " 没有安装，请换一个" }
        guard store.assistantReady else { return provider.title + " 还没设置好密钥或模型" }
        guard provider.isAPI else { return "正在使用 " + provider.title + "（本机账号）" }
        let model = store.apiCredentials?.model ?? ""
        let vision: String = {
            switch store.visionChecks[provider.id + "|" + model] {
            case true?: return "，支持图片识别"
            case false?: return "，看不了图"
            default: return "，看图未验证"
            }
        }()
        return "正在使用 \(provider.title)（\(model)）" + vision
    }

    private var visionDestination: String {
        switch store.assistantProvider {
        case "codex": return "Codex / OpenAI"
        case "claude": return "Claude Code / Anthropic"
        case "antigravity": return "Antigravity"
        default: return (store.currentProvider?.title ?? "AI") + " API"
        }
    }
}

private struct VisionConsentSheet: View {
    var destination: String
    @State var extended: Bool
    var allow: (Bool) -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "eye").font(.title2).foregroundStyle(.secondary).frame(width: 35)
                VStack(alignment: .leading, spacing: 6) {
                    Text("允许 AI 看照片").font(.title2.weight(.semibold))
                    Text("让对话建议更贴合照片内容").foregroundStyle(.secondary)
                }
            }
            Text("开启后，当前照片的缩小预览会自动发送至所选 AI 服务，用于生成建议。对话时，所选照片、参考图和选择的区域也可能发送。原图文件保留在本机。")
                .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("发送到").foregroundStyle(.secondary); Spacer(); Text(destination) }
                HStack { Text("图片大小").foregroundStyle(.secondary); Spacer(); Text("最长边约 1024 像素") }
            }.font(.callout).padding(14).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            Text("通常调整后会再发一次缩小预览用于复看。使用账号会消耗额度，API 服务可能收费。不同意看图不影响滑块和风格。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            Toggle("允许单张在必要时再复看一次", isOn: $extended)
            Text("默认关闭。开启后，仅在第一次复看实际修正结果时，再发送一张缩小预览；可能额外计费。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("暂不使用", action: cancel).keyboardShortcut(.cancelAction)
                Button("允许看图") { allow(extended) }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 540)
    }
}

struct APISettingsSheet: View {
    @Bindable var store: WorkspaceStore
    var provider: AssistantProvider
    var done: () -> Void
    /// 保存成功后调用（设置窗口里用来把它设为当前使用）
    var onSave: () -> Void = {}
    @State private var key = ""
    @State private var model = ""
    @State private var baseURL = ""
    @State private var fetched: [String] = []
    @State private var fetching = false
    @State private var manualModel = false
    @State private var result: (ok: Bool, text: String)?
    @State private var visionResult: (ok: Bool, text: String)?
    @State private var checkingVision = false
    private var visionLabel: String {
        switch store.visionChecks[provider.id + "|" + trimmedModel] {
        case true?: return "这个模型能看图（已测过）"
        case false?: return "上次测试：这个模型看不了图"
        default: return "看图能力未验证"
        }
    }

    private static let manualTag = "\u{0}manual"
    /// 选「手动填写…」时显示输入框，其余选项直接作为模型名。
    private var modelChoice: Binding<String> {
        Binding(get: { manualModel ? Self.manualTag : trimmedModel },
                set: { value in
                    if value == Self.manualTag { manualModel = true } else { model = value; manualModel = false }
                })
    }
    private var savedKey: Bool { store.apiKeySaved(provider.id) }
    /// 显示和按钮状态只看「存过密钥」标记；真正要用密钥（测试、保存）时才读钥匙串
    private var hasKey: Bool { !key.isEmpty || savedKey }
    private var effectiveKey: String { key.isEmpty ? store.apiKeys[provider.id] ?? "" : cleanedKey }
    private func resolvedKey() -> String {
        if !key.isEmpty { return cleanedKey }
        if let cached = store.apiKeys[provider.id], !cached.isEmpty { return cached }
        let stored = Keychain.read(provider.id) ?? ""
        store.apiKeys[provider.id] = stored
        return stored
    }
    /// 去掉粘贴时混进来的空白和不可见字符，全角转半角；密钥只含 ASCII。
    private var cleanedKey: String {
        String(String.UnicodeScalarView(key.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            $0.isASCII && $0.properties.isWhitespace == false && $0.value >= 0x21 && $0.value < 0x7f
        }))
    }
    private var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedURL: String { baseURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        hasKey && !trimmedModel.isEmpty && (!provider.needsBaseUrl || !trimmedURL.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("用你自己的 \(provider.title) API 账号。密钥保存在本机钥匙串，不写入项目文件或聊天记录。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 8)
            Form {
                Section {
                    if provider.needsBaseUrl {
                        TextField("接口地址", text: $baseURL, prompt: Text("https://…/v1"))
                    }
                    SecureField("API 密钥", text: $key, prompt: Text(savedKey ? "已保存，留空则不修改" : "粘贴密钥"))
                    Picker("模型", selection: modelChoice) {
                        if !fetched.isEmpty {
                            Section("服务商当前提供（最新在前）") {
                                ForEach(Array(fetched.enumerated()), id: \.element) { index, name in
                                    Text(index == 0 ? name + "（最新）" : name).tag(name)
                                }
                            }
                        }
                        let preset = provider.models.filter { !fetched.contains($0) }
                        if !preset.isEmpty && fetched.isEmpty {
                            Section("预置（填好密钥后会换成服务商的最新列表）") { ForEach(preset, id: \.self) { Text($0).tag($0) } }
                        }
                        if !trimmedModel.isEmpty && !fetched.contains(trimmedModel) && !(fetched.isEmpty && provider.models.contains(trimmedModel)) {
                            Text(trimmedModel).tag(trimmedModel)
                        }
                        Divider()
                        Text("手动填写…").tag(Self.manualTag)
                    }
                    if manualModel {
                        TextField("模型名称", text: $model, prompt: Text("按服务商文档填写"))
                    }
                } footer: {
                    Text("测试连接只确认密钥和地址可用、读取模型列表；看图测试会发一张程序生成的小测试图（不是你的照片），消耗很少额度。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    HStack(spacing: 10) {
                        Button(fetching ? "正在测试…" : "测试连接") { testConnection() }
                            .disabled(fetching || !hasKey || (provider.needsBaseUrl && trimmedURL.isEmpty))
                        if fetching { ProgressView().controlSize(.small) }
                        if let result {
                            Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(result.ok ? Color.green : Color.orange)
                                .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: 10) {
                        Button(checkingVision ? "正在测试…" : "看图测试") { testVision() }
                            .disabled(checkingVision || !hasKey || trimmedModel.isEmpty || (provider.needsBaseUrl && trimmedURL.isEmpty))
                        if checkingVision { ProgressView().controlSize(.small) }
                        if let vision = visionResult {
                            Label(vision.text, systemImage: vision.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(vision.ok ? Color.green : Color.orange)
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(visionLabel).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }.formStyle(.grouped).scrollDisabled(true).frame(height: provider.needsBaseUrl ? 370 : 330)
            HStack {
                if savedKey {
                    Button("删除密钥") { store.saveAPISettings(provider: provider.id, key: "", model: trimmedModel, baseURL: trimmedURL); done() }
                }
                Spacer()
                Button("保存并使用") {
                    store.saveAPISettings(provider: provider.id, key: key.isEmpty ? nil : cleanedKey,
                                          model: trimmedModel, baseURL: trimmedURL)
                    key = ""; onSave()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!canSave)
            }.padding(.horizontal, 24).padding(.bottom, 20)
        }
        .onAppear {
            model = store.apiModels[provider.id] ?? provider.models.first ?? ""
            baseURL = store.customBaseURL
            // 存过密钥就自动拉一次模型列表（不收费），最新的排最前，免得名单过时
            if savedKey && (!provider.needsBaseUrl || !trimmedURL.isEmpty) { loadModels(pickNewest: store.apiModels[provider.id] == nil) }
        }
        .onChange(of: key) { _, _ in result = nil; fetched = [] }
        .onChange(of: baseURL) { _, _ in result = nil; fetched = [] }
    }

    private func testVision() {
        checkingVision = true; visionResult = nil
        let secret = resolvedKey(), name = trimmedModel
        Task {
            defer { checkingVision = false }
            do {
                let (ok, detail) = try await store.checkVision(provider: provider.id, key: secret, model: name,
                                                               baseURL: provider.needsBaseUrl ? trimmedURL : "")
                visionResult = (ok, ok ? "能看图：" + detail : "看不了图：" + detail)
            } catch { visionResult = (false, error.localizedDescription) }
        }
    }

    private func loadModels(pickNewest: Bool) {
        let secret = resolvedKey(), address = provider.needsBaseUrl ? trimmedURL : ""
        guard !secret.isEmpty else { return }
        Task {
            guard let models = try? await store.fetchModels(provider: provider.id, key: secret, baseURL: address) else { return }
            fetched = ModelList.newestFirst(models)
            if pickNewest, let newest = fetched.first { model = newest }
        }
    }

    private func testConnection() {
        fetching = true; result = nil
        let secret = resolvedKey()
        let address = provider.needsBaseUrl ? trimmedURL : ""
        Task {
            defer { fetching = false }
            do {
                let models = try await store.fetchModels(provider: provider.id, key: secret, baseURL: address)
                guard resolvedKey() == secret,
                      (provider.needsBaseUrl ? trimmedURL : "") == address else { return }
                fetched = ModelList.newestFirst(models)
                result = (true, models.isEmpty ? "接口已响应，模型能力未验证" : "已获取 \(fetched.count) 个模型，按新旧排序，能力未验证")
            } catch {
                guard resolvedKey() == secret,
                      (provider.needsBaseUrl ? trimmedURL : "") == address else { return }
                result = (false, error.localizedDescription)
            }
        }
    }
}

/// 从左到右排，放不下就换行（建议标签用）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].items.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

/// 按空行拆分独立段落、自动整理要点缩进，提升长短回复的阅读舒适度。
private struct FormattedReplyText: View {
    let text: String

    private var blocks: [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        if let bullet = stripBullet(line) {
                            HStack(alignment: .top, spacing: 6) {
                                Text("•").font(.callout).foregroundStyle(.secondary)
                                Text(bullet).font(.callout).lineSpacing(4).inspectorTextSelection()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(line).font(.callout).lineSpacing(4).inspectorTextSelection()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func stripBullet(_ line: String) -> String? {
        for prefix in ["- ", "• ", "· "] {
            if line.hasPrefix(prefix) { return String(line.dropFirst(prefix.count)) }
        }
        return nil
    }
}

/// 整行可点的「查看实际调整」折叠条，替代点击热区偏小的原生 DisclosureGroup。
private struct ExpandableNotesRow: View {
    let notes: [String]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text("查看画面分析与实际调整")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).foregroundStyle(.secondary).inspectorTextSelection()
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

/// 「把这套色调应用到全部」的场景体检分流确认卡。
private struct BatchToneCardView: View {
    @Bindable var store: WorkspaceStore
    let messageID: UUID
    let card: BatchToneCard
    @State private var representativeID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if card.state == "done" {
                Label(card.resultSummary, systemImage: card.issues.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.callout.weight(.medium)).foregroundStyle(card.issues.isEmpty ? .green : .yellow)
                let retryCount = card.issues.filter { $0.retrySnapshot != nil }.count
                if retryCount > 0 {
                    Button("重试失败的 \(retryCount) 张") { store.executeBatchToneSync(messageID: messageID, retry: true) }
                        .buttonStyle(.bordered).disabled(store.chatting || store.controlsBlocked)
                }
            } else if card.state == "chooseSample" {
                if let overview = card.overview {
                    Text("\(overview.total) 张 · \(overview.adjusted) 张已有调色"
                         + (overview.unavailable == 0 ? "" : " · \(overview.unavailable) 张待复核"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if card.overviewPending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在找各场景的代表样片").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(card.representatives) { item in
                    Button {
                        representativeID = representativeID == item.id ? nil : item.id
                    } label: {
                        HStack(spacing: 8) {
                            LocalPhoto(path: item.thumbnail, fill: true).frame(width: 42, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CullMetrics.sceneTitle(item.scene) + " · \(item.count) 张").font(.caption.weight(.medium))
                                Text(item.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if representativeID == item.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.cyan) }
                        }.padding(5).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(store.chatting || store.controlsBlocked)
                }
                FlowLayout(spacing: 8) {
                    Button(card.representatives.isEmpty ? "先调一张样片" : "生成样片方向") {
                        store.chooseBatchToneSample(messageID: messageID, makeNew: true, representativeID: representativeID)
                    }
                        .buttonStyle(.borderedProminent)
                        .disabled(card.overviewPending || store.chatting || store.controlsBlocked || !store.assistantReady || !store.visionEnabled)
                    Button(representativeID == nil ? "沿用当前样张" : "沿用所选样张") {
                        store.chooseBatchToneSample(messageID: messageID, makeNew: false, representativeID: representativeID)
                    }
                        .buttonStyle(.bordered).disabled(store.chatting || store.controlsBlocked)
                }
            } else if card.state == "dismissed" {
                Text("已取消批量统一。").font(.callout).foregroundStyle(.secondary)
            } else if card.state == "applying" {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在统一色调并匹配曝光…").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                if !card.mismatchItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("建议保留原调色的 \(card.mismatchItems.count) 张")
                            .font(.caption.weight(.semibold)).foregroundStyle(.yellow)
                        ForEach(card.mismatchItems.prefix(4)) { item in
                            HStack(spacing: 8) {
                                LocalPhoto(path: item.thumbnail, fill: true)
                                    .frame(width: 34, height: 26)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.caption).lineLimit(1)
                                    Text(item.reason).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        if card.mismatchItems.count > 4 {
                            Text("还有 \(card.mismatchItems.count - 4) 张建议保留").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                let total = card.fitIDs.count + card.mismatchItems.count
                FlowLayout(spacing: 8) {
                    if !card.fitIDs.isEmpty {
                        Button(card.mismatchItems.isEmpty ? "应用到全部 \(card.fitIDs.count) 张" : "应用到合适的 \(card.fitIDs.count) 张") {
                            store.executeBatchToneSync(messageID: messageID, includeMismatch: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.chatting || store.controlsBlocked)
                    }
                    if !card.mismatchItems.isEmpty && card.scope != .similar {
                        Button("全部应用（\(total) 张）") {
                            store.executeBatchToneSync(messageID: messageID, includeMismatch: true)
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.chatting || store.controlsBlocked)
                    }
                    Button("不用了") { store.dismissBatchTone(messageID: messageID) }
                        .buttonStyle(.bordered)
                        .disabled(store.chatting)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(white: 0.25), lineWidth: 1))
    }
}
