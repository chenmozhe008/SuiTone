import SwiftUI

/// 调整页：顶部横向 5 分区（风格／基础／精调／人像／局部），单屏直达不长滚；全部改同一份参数，AI 改完滑块同步移动。
struct AdjustPanel: View {
    private enum AdjustSubTab: String, CaseIterable, Identifiable {
        case style = "风格"
        case basic = "基础"
        case pro = "精调"
        case portrait = "人像"
        case local = "局部"
        var id: String { rawValue }
    }

    @Bindable var store: WorkspaceStore
    @State private var subTab: AdjustSubTab = .basic
    @State private var forceShowPortrait = false
    @State private var expandedStyles = false
    @State private var expanded: Set<String> = ["light", "color"]
    @State private var curvesExpanded = true
    @State private var mixExpanded = false
    @State private var wheelsExpanded = true
    @State private var sharpExpanded = false

    init(store: WorkspaceStore) {
        self.store = store
        if store.canEditPortrait && store.portraitEditingPhotoID == store.currentID {
            _subTab = State(initialValue: .portrait)
        } else if store.localRegion != nil {
            _subTab = State(initialValue: .local)
        } else if let focus = store.toneControlFocus, store.currentID == focus.photoID {
            switch focus.destination {
            case .curves, .hsl, .wheels, .sharpen: _subTab = State(initialValue: .pro)
            default: _subTab = State(initialValue: .basic)
            }
            _expanded = State(initialValue: [focus.destination.group])
        }
    }

    private var styles: [StylePreset] {
        store.styleOrder(for: store.styleFamily)
    }
    private var availableRegions: [String] {
        RegionNames.all.filter { store.analysis?.regions[$0]?.available == true }
            + (store.current?.parameters.manualMasks.keys.sorted() ?? [])
    }

    private func regionIcon(_ key: String) -> String {
        switch key {
        case "subject": return "viewfinder"
        case "sky": return "cloud.sun"
        case "water": return "water.waves"
        case "land": return "mountain.2"
        case "person": return "person"
        case "background": return "rectangle.on.rectangle"
        default: return "lasso"
        }
    }

    private func regionTitle(_ key: String) -> String {
        guard key.hasPrefix("selection-"), let keys = store.current?.parameters.manualMasks.keys.sorted(),
              let index = keys.firstIndex(of: key) else { return RegionNames.title(key) }
        return "选区 \(index + 1)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.current != nil {
                adjustSubTabBar
                AppleHairline()
                if subTab == .basic || subTab == .pro {
                    ProHistogramCard(path: store.current?.previewPath ?? store.current?.imported.original,
                                     expanded: $store.showHistogram)
                }
            }
            ScrollViewReader { proxy in
                adjustmentScroll.onChange(of: store.toneControlFocus, initial: true) { _, focus in
                    guard let focus, store.currentID == focus.photoID else { return }
                    expanded.insert(focus.destination.group)
                    switch focus.destination {
                    case .curves: subTab = .pro; curvesExpanded = true
                    case .hsl: subTab = .pro; mixExpanded = true
                    case .wheels: subTab = .pro; wheelsExpanded = true
                    case .sharpen: subTab = .pro; sharpExpanded = true
                    default: subTab = .basic
                    }
                    Task { @MainActor in
                        await Task.yield()
                        guard store.toneControlFocus == focus, store.inspectorTab == "adjust" else { return }
                        proxy.scrollTo(focus.destination, anchor: .top)
                    }
                }
                .onChange(of: store.portraitEditingPhotoID) { _, id in
                    if id != nil && id == store.currentID && store.canEditPortrait { subTab = .portrait }
                }
                .onChange(of: store.localRegion) { _, region in
                    if region != nil { subTab = .local }
                }
                .onChange(of: store.requestedAdjustSubTab, initial: true) { _, req in
                    guard let req else { return }
                    switch req {
                    case "style": subTab = .style
                    case "basic": subTab = .basic
                    case "pro": subTab = .pro
                    case "portrait": if showPortraitTab { subTab = .portrait }
                    case "local": subTab = .local
                    default: break
                    }
                    store.requestedAdjustSubTab = nil
                }
                .onChange(of: store.currentID) { _, _ in
                    forceShowPortrait = false
                    if subTab == .portrait && !showPortraitTab {
                        subTab = .basic
                    }
                }
            }
        }
    }

    private var showPortraitTab: Bool {
        store.canEditPortrait || tabHasEdits(.portrait) || forceShowPortrait
    }

    private var visibleSubTabs: [AdjustSubTab] {
        showPortraitTab ? [.style, .basic, .pro, .portrait, .local] : [.style, .basic, .pro, .local]
    }

    private func tabHasEdits(_ tab: AdjustSubTab) -> Bool {
        guard let p = store.current?.parameters else { return false }
        switch tab {
        case .style:
            guard let name = store.current?.lookName, !name.isEmpty else { return false }
            return name != "原图" && name != "自定义"
        case .basic:
            return abs(p.exposure) > 0.01 || abs(p.contrast) > 0.01 || abs(p.highlights) > 0.01
                || abs(p.shadows) > 0.01 || abs(p.whites) > 0.01 || abs(p.blacks) > 0.01
                || abs(p.light) > 0.01 || abs(p.vibrance) > 0.01 || abs(p.texture) > 0.01
                || abs(p.temperature) > 0.01 || abs(p.tint) > 0.01 || abs(p.saturation - 1) > 0.01
                || abs(p.colorDensity) > 0.01 || abs(p.highlightRollOff) > 0.01
                || abs(p.dehazeAmt) > 0.01 || abs(p.clarity) > 0.01 || abs(p.fade) > 0.01
        case .pro:
            let hasCurves = p.curves.values.contains { pts in
                pts.count > 2 || pts.contains { abs($0[0] - $0[1]) > 0.005 }
            }
            let hasHSL = p.hsl.values.contains { band in
                band.values.contains { abs($0) > 0.005 }
            }
            let hasWheels = p.shadowChroma > 0.01 || p.midtoneChroma > 0.01 || p.highlightChroma > 0.01 || abs(p.colorBalance) > 0.01
            return !p.lutId.isEmpty || p.sharpenAmount > 0.01 || hasCurves || hasHSL || hasWheels
        case .portrait:
            let hasStudio = p.portraitZones.values.contains { $0 > 0.005 } || p.portraitShape.values.contains { $0 > 0.005 }
            return abs(p.faceLight) > 0.01 || p.skinDeyellow > 0.01 || p.skinSpotFade > 0.01
                || p.groupFaceBalance > 0.01 || p.skinRosy > 0.01 || p.smooth > 0.01 || p.bright > 0.01 || hasStudio
        case .local:
            return p.local.values.contains { !$0.isNeutral }
        }
    }

    private var adjustSubTabBar: some View {
        HStack(spacing: 2) {
            ForEach(visibleSubTabs) { tab in
                let selected = subTab == tab
                Button {
                    store.finishEditing()
                    if tab != .pro { store.stopSharpDetail() }
                    if tab != .portrait { store.portraitEditingPhotoID = nil }
                    if tab != .local { store.localRegion = nil }
                    subTab = tab
                    if let window = NSApp.keyWindow, let view = window.contentView {
                        window.invalidateCursorRects(for: view)
                        NSCursor.arrow.set()
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Text(tab.rawValue)
                        if tabHasEdits(tab) {
                            Circle().fill(ToolAccent.blue.border).frame(width: 4.5, height: 4.5)
                        }
                    }
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.68))
                    .frame(maxWidth: .infinity).frame(height: 27)
                    .background(selected ? Color.white.opacity(0.20) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .appleGlassCapsule()
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var adjustmentScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if store.current == nil {
                    Text("导入照片后可在这里调整。").font(.callout).foregroundStyle(.secondary).padding(14)
                } else {
                    if store.targets.count > 1, let photo = store.current {
                        Text("已选 \(store.targets.count) 张。风格应用到所选照片，滑块和 LUT 只调整当前的「\(photo.imported.name)」。")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 6))
                            .padding(.horizontal, 12).padding(.top, 10)
                    }
                    switch subTab {
                    case .style:
                        VStack(alignment: .leading, spacing: 14) {
                            styleSection
                            Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                            ReferencePanel(store: store).disabled(store.importing)
                        }.padding(12)
                    case .basic:
                        group("light", "光线", master: \.light, auto: true) {
                            slider("曝光", \.exposure, -3...3, reset: 0) { String(format: "%+.1f", $0) }
                            slider("对比", \.contrast, 0...2, reset: 0) { String(format: "%.0f", $0 * 100) }
                            slider("高光", \.highlights, -1...1, reset: 0)
                            slider("高光柔化", \.highlightRollOff, 0...1, reset: 0) { String(format: "%.0f%%", $0 * 100) }
                                .help("平滑收住亮部层次，避免亮处变成一片白。")
                            slider("阴影", \.shadows, -1...1, reset: 0)
                            slider("白色", \.whites, -1...1, reset: 0)
                            slider("黑色", \.blacks, -1...1, reset: 0)
                        }.id(ToneControlDestination.light)
                        group("color", "颜色", master: \.vibrance, auto: true) {
                            slider("色温", \.temperature, -1...1, reset: 0)
                            slider("色调", \.tint, -1...1, reset: 0)
                            slider("饱和", \.saturation, 0...2, reset: 1) { String(format: "%+.0f", ($0 - 1) * 100) }
                            slider("色彩密度", \.colorDensity, 0...1, reset: 0) { String(format: "%.0f%%", $0 * 100) }
                                .help("让浓色更沉稳，尽量保留中性灰与肤色。")
                        }.id(ToneControlDestination.color)
                        group("texture", "质感", master: \.texture, auto: false, detail: "去雾、褪黑、清晰度") {
                            slider("去雾", \.dehazeAmt, 0...1, reset: 0) { String(format: "%.0f", $0 * 100) }
                            slider("褪黑", \.fade, 0...1, reset: 0) { String(format: "%.0f", $0 * 100) }
                            slider("清晰度", \.clarity, -1...1, reset: 0)
                        }.id(ToneControlDestination.texture)
                    case .pro:
                        VStack(alignment: .leading, spacing: 14) {
                            ToneCurveControl(store: store, expanded: $curvesExpanded).id(ToneControlDestination.curves)
                            Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                            LookupTableControl(store: store)
                            Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                            ColorAdjustmentTools(store: store, mixExpanded: $mixExpanded, wheelsExpanded: $wheelsExpanded)
                            Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                            VStack(alignment: .leading, spacing: 0) {
                                let sharpEdited = (store.current?.parameters.sharpenAmount ?? 0) > 0.01
                                HStack(spacing: 6) {
                                    Button {
                                        withAnimation(.easeOut(duration: 0.16)) { sharpExpanded.toggle() }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Color(white: 0.56))
                                                .rotationEffect(.degrees(sharpExpanded ? 90 : 0))
                                                .frame(width: 12)
                                            Text("锐化")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.90))
                                            if sharpEdited {
                                                Circle().fill(ToolAccent.blue.border).frame(width: 5, height: 5)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .frame(height: 36)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    if sharpEdited {
                                        Button {
                                            store.change("重置锐化") {
                                                $0.sharpenAmount = 0; $0.sharpenRadius = 1; $0.sharpenDetail = 0.25; $0.sharpenMask = 0
                                            }
                                        } label: {
                                            Image(systemName: "arrow.counterclockwise")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color(white: 0.68))
                                                .frame(width: 24, height: 24)
                                                .contentShape(Rectangle())
                                        }.buttonStyle(.plain).help("重置锐化")
                                    }
                                }
                                if sharpExpanded {
                                    VStack(alignment: .leading, spacing: 9) {
                                        let inspecting = store.sharpDetailPoint != nil
                                        Button {
                                            if inspecting { store.stopSharpDetail() }
                                            else { store.startSharpDetail() }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                                                Text(inspecting ? "返回整图" : "100% 细节预览").font(.system(size: 12, weight: .medium))
                                            }
                                            .foregroundStyle(Color.white.opacity(inspecting ? 1 : 0.90))
                                            .padding(.horizontal, 10).frame(height: 27)
                                            .background(inspecting ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color(white: 0.22)),
                                                        in: RoundedRectangle(cornerRadius: 6.5))
                                            .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(inspecting ? ToolAccent.blue.border.opacity(0.8) : Color.white.opacity(0.11), lineWidth: 1))
                                        }.buttonStyle(.plain).disabled(store.current?.ready != true)
                                        slider("数量", \.sharpenAmount, 0...1.5, reset: 0, inspectDetail: true) { String(format: "%.0f", $0 * 100) }
                                        slider("半径", \.sharpenRadius, 0.5...3, reset: 1, inspectDetail: true) { String(format: "%.1f", $0) }
                                        slider("细节", \.sharpenDetail, 0...1, reset: 0.25, inspectDetail: true) { String(format: "%.0f", $0 * 100) }
                                        slider("边缘", \.sharpenMask, 0...1, reset: 0, inspectDetail: true) { String(format: "%.0f", $0 * 100) }
                                    }.padding(.top, 4).padding(.bottom, 10)
                                }
                            }.onChange(of: sharpExpanded) { _, open in if !open { store.stopSharpDetail() } }
                                .id(ToneControlDestination.sharpen)
                        }.padding(12)
                    case .portrait:
                        portraitSection.padding(12)
                    case .local:
                        VStack(alignment: .leading, spacing: 12) {
                            if let region = store.localRegion {
                                localSection(region)
                            } else {
                                regionSection
                                if !showPortraitTab {
                                    Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                                    Button {
                                        forceShowPortrait = true
                                        subTab = .portrait
                                    } label: {
                                        HStack {
                                            Label("手动打开人像精修", systemImage: "face.smiling")
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption2)
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                        .padding(.vertical, 4)
                                    }.buttonStyle(.plain)
                                        .help("当前照片未自动检测到人脸；如画面中有人像可手动打开人像工具")
                                }
                            }
                        }.padding(12)
                    }
                }
            }.disabled(store.toneControlsBlocked)
        }
    }

    private var portraitSection: some View {
        let noFace = store.analysis?.regions["face-light"]?.available == false
        let spots = store.analysis?.regions["face-spots"]?.available == true
        let balance = store.analysis?.regions["face-balance"]?.available == true
        let p = store.current?.parameters
        let hasTonePortraitEdits = p.map {
            abs($0.faceLight) > 0.01 || $0.skinDeyellow > 0.01 || $0.skinSpotFade > 0.01
                || $0.groupFaceBalance > 0.01 || $0.skinRosy > 0.01 || $0.smooth > 0.01 || $0.bright > 0.01
        } ?? false
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ToolAccent.blue.text)
                        .frame(width: 26, height: 26)
                        .background(ToolAccent.blue.text.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("光影与肤色").font(.system(size: 13, weight: .semibold))
                        Text("实时调节 · 点右侧眼睛预览作用区域").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if hasTonePortraitEdits {
                        Button("复位") {
                            store.finishEditing()
                            store.showLocalOverlay(nil)
                            store.change("复位人像调整") {
                                $0.faceLight = 0
                                $0.skinDeyellow = 0
                                $0.skinSpotFade = 0
                                $0.groupFaceBalance = 0
                                $0.skinRosy = 0
                                $0.smooth = 0
                                $0.bright = 0
                            }
                        }
                        .buttonStyle(MatteActionStyle())
                        .help("将人像光影与肤色滑块归零")
                    }
                }

                portraitSliderRow("人脸补光", \.faceLight, in: -1...1, overlayRegion: "face-light", overlayHelp: "预览人脸补光区域", disabled: noFace)
                if noFace {
                    Text("未识别到可单独补光的人脸，可用选区工具手动框选。")
                        .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.54))
                }
                portraitSliderRow("肤色去黄", \.skinDeyellow, in: 0...1, overlayRegion: "skin", overlayHelp: "预览肤色区域", disabled: noFace)
                portraitSliderRow("淡化小红点", \.skinSpotFade, in: 0...1, overlayRegion: "face-spots", overlayHelp: "预览淡化区域", disabled: !spots)
                    .accessibilityIdentifier("portrait-spot-fade")
                if !spots && store.analysis != nil {
                    Text("当前画面未识别到需要淡化的小红点。")
                        .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.54))
                }
                if balance {
                    portraitSliderRow("合影暗脸均衡", \.groupFaceBalance, in: 0...1, overlayRegion: "face-balance", overlayHelp: "预览提亮的人脸", disabled: false)
                        .accessibilityIdentifier("portrait-group-face-balance")
                }
            }
            .padding(13)
            .appleGlassCard(cornerRadius: 14)

            PortraitStudioPanel(store: store)
        }
    }

    private func portraitSliderRow(_ title: String, _ parameter: WritableKeyPath<AdjustmentParameters, Double>,
                                   in range: ClosedRange<Double>, overlayRegion: String, overlayHelp: String, disabled: Bool) -> some View {
        let showingOverlay = store.overlay == overlayRegion
        let binding = Binding<Double>(get: {
            store.current?.parameters[keyPath: parameter] ?? 0
        }, set: { value in
            if !store.overlay.isEmpty { store.showLocalOverlay(nil) }
            store.beginEditing(title)
            store.update { $0[keyPath: parameter] = value; $0.enabled["portrait"] = true }
        })
        return HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(disabled ? Color.white.opacity(0.34) : Color.white.opacity(0.84))
                .lineLimit(1)
                .frame(width: 74, alignment: .leading)
                .onTapGesture(count: 2) {
                    guard !disabled else { return }
                    binding.wrappedValue = 0
                    store.finishEditing()
                }
                .help("双击复位「\(title)」")
            ProSliderTrack(value: binding, range: range, title: title, reset: 0, onEnd: store.finishEditing)
                .accessibilityLabel(title)
                .disabled(disabled)
                .opacity(disabled ? 0.42 : 1)
            Text(String(format: range.lowerBound < 0 ? "%+.0f%%" : "%.0f%%", binding.wrappedValue * 100))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(disabled ? Color.white.opacity(0.30) : Color.white.opacity(0.58))
                .lineLimit(1)
                .frame(width: 44, alignment: .trailing)
            Button {
                store.showOriginal = false
                store.splitCompare = false
                store.showLocalOverlay(showingOverlay ? nil : overlayRegion)
            } label: {
                Image(systemName: showingOverlay ? "eye.fill" : "eye")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(showingOverlay ? Color.white : Color.white.opacity(disabled ? 0.24 : 0.56))
                    .frame(width: 24, height: 24)
                    .background(showingOverlay ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.75) : Color.white.opacity(0.06), in: Circle())
                    .overlay(Circle().strokeBorder(showingOverlay ? Color.white.opacity(0.28) : Color.white.opacity(0.08), lineWidth: 0.65))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .help(overlayHelp)
            .accessibilityLabel(overlayHelp)
        }
    }

    // MARK: 风格

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("风格").font(.headline)
                Spacer(minLength: 8)
                Menu {
                    styleGroup("智能推荐", "recommended")
                    Divider()
                    styleGroup("人像清新", "portrait")
                    styleGroup("胶片模拟", "film")
                    styleGroup("商业活动", "event")
                    styleGroup("风光城市", "landscape")
                    styleGroup("美食静物", "still")
                    styleGroup("轻修黑白", "monochrome")
                    Divider()
                    styleGroup("我的风格", "mine")
                    Menu("按调整类型浏览") {
                        styleGroup("轻微调整", "natural")
                        styleGroup("风格化调整", "creative")
                    }
                } label: {
                    Text(styleGroupTitle).lineLimit(1)
                }.fixedSize().controlSize(.small).disabled(store.controlsBlocked)
                    .accessibilityLabel("选择风格分组")
            }
            .onChange(of: store.styleFamily) { _, _ in
                expandedStyles = false
                store.styleFillTask?.cancel()
                store.loadStyleTiles()
            }
            if store.styleFamily == "mine" {
                myStyles.disabled(store.importing)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3), spacing: 8) {
                    ForEach(expandedStyles ? styles : Array(styles.prefix(6))) { style in
                        Button { store.applyStyle(style.id) } label: {
                            styleTile(title: style.title, tile: store.styleTiles[style.id], icon: "camera.filters",
                                      selected: store.current?.lookName == style.title,
                                      loading: store.styleTiles[style.id] == nil)
                        }.buttonStyle(.plain).disabled(store.importing).help(style.detail + "，应用到" + store.scopeLabel)
                    }
                }
                // 放在缩略图正下方：看完前几款，眼睛自然落到这里。
                if styles.count > 6 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { expandedStyles.toggle() }
                        if expandedStyles { store.ensureStyleTiles(for: store.styleFamily) }
                        else { store.styleFillTask?.cancel() }
                    } label: {
                        HStack(spacing: 6) {
                            Text(expandedStyles ? "收起" : "展开全部 \(styles.count) 款")
                            Image(systemName: expandedStyles ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }.font(.callout.weight(.semibold)).foregroundStyle(Color(red: 0.62, green: 0.86, blue: 1))
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(Color(red: 0.17, green: 0.27, blue: 0.34), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 0.35, green: 0.61, blue: 0.73).opacity(0.55)))
                    }.buttonStyle(.plain).disabled(store.importing)
                }
            }
            slider("强度", \.effectStrength, 0...1, reset: 1) { String(format: "%.0f", $0 * 100) }
        }
    }

    private var styleGroupTitle: String {
        ["recommended": "智能推荐", "portrait": "人像清新", "film": "胶片模拟",
         "event": "商业活动", "landscape": "风光城市", "still": "美食静物",
         "monochrome": "轻修黑白", "mine": "我的风格",
         "natural": "轻微调整", "creative": "风格化调整"][store.styleFamily] ?? "智能推荐"
    }

    private func styleGroup(_ title: String, _ id: String) -> some View {
        Button {
            store.styleFamily = id
        } label: {
            if store.styleFamily == id { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }

    private var myStyles: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.myStyles.isEmpty {
                Text("把满意的调整存下来，以后一键套用。").font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3), spacing: 8) {
                    ForEach(store.myStyles) { style in
                        Button { store.applyMyStyle(style) } label: {
                            styleTile(title: style.name, tile: nil, icon: "star", selected: store.current?.lookName == style.name)
                        }.buttonStyle(.plain).help("应用到" + store.scopeLabel)
                            .contextMenu { Button("删除这个风格") { store.myStyles.removeAll { $0.id == style.id } } }
                    }
                }
            }
            HStack(spacing: 6) {
                Button("存为我的风格", systemImage: "plus") { store.saveMyStyle() }
                Spacer(minLength: 0)
                Button("载入文件…") { store.importStyleFile() }.help("载入同事发来的风格文件")
                Button("存成文件…") { store.exportStyleFile() }.disabled(store.current == nil).help("把当前调整存成文件，发给同事")
            }
        }
    }

    private func styleTile(title: String, tile: String?, icon: String, selected: Bool,
                           loading: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let tile {
                    // 风格比较要看同一个完整构图；居中铺满会把人像上方的眼睛裁掉。
                    Color.clear.overlay { LocalPhoto(path: tile) }
                }
                else if loading {
                    // 还在算：给个明确的占位，而不是一张会突然被替换的图标。
                    ZStack {
                        Rectangle().fill(Color(white: 0.13))
                        ProgressView().controlSize(.mini).scaleEffect(0.72)
                    }
                }
                else { Image(systemName: icon).font(.title3).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(height: 76).frame(maxWidth: .infinity).background(Color(white: 0.11))
            Text(title).font(.callout).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 6)
        }.background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color(white: 0.9) : .clear, lineWidth: 2))
    }

    // MARK: 光线／颜色／质感

    /// Lightroom / Final Cut Pro 风格全宽无卡片折叠分区：统一对齐左轴 + 1px 深黑刻线分隔。
    private func group<Content: View>(_ key: String, _ title: String, master: WritableKeyPath<AdjustmentParameters, Double>,
                                      auto: Bool, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        let open = expanded.contains(key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        if open {
                            expanded.remove(key)
                            if key == "texture" { store.stopSharpDetail() }
                        } else { expanded.insert(key) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(white: 0.52))
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(white: 0.88))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Spacer()
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(Color(white: 0.48)) }
                if auto {
                    Button("自动") { store.autoAdjust(key) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Color.white.opacity(0.085), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                }
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(Color(white: 0.155))

            VStack(spacing: 7) {
                slider("整体", master, key == "texture" ? 0...1 : -1...1, reset: 0) {
                    key == "texture" ? String(format: "%.0f", $0 * 100) : String(format: "%+.0f", $0 * 100)
                }.accessibilityLabel(title + "整体")
                if open { content() }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Rectangle().fill(Color.black.opacity(0.68)).frame(height: 1)
        }
    }

    private func slider(_ title: String, _ key: WritableKeyPath<AdjustmentParameters, Double>, _ range: ClosedRange<Double>,
                        reset: Double, inspectDetail: Bool = false, display: ((Double) -> String)? = nil) -> some View {
        ValueSlider(title: title, value: Binding(get: { store.current?.parameters[keyPath: key] ?? reset }, set: { value in
            if inspectDetail { store.startSharpDetail() }
            store.beginEditing(title); store.update { $0[keyPath: key] = value }
        }), range: range, reset: reset, display: display ?? { String(format: "%+.0f", $0 * 100) }, onEnd: store.finishEditing)
    }

    // MARK: 局部

    private var regionSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "square.on.circle")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ToolAccent.blue.text)
                    .frame(width: 26, height: 26)
                    .background(ToolAccent.blue.text.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("局部调整").font(.system(size: 13, weight: .semibold))
                    Text("悬停预览遮罩 · 点击单独调色，也可直接点照片")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .task(id: store.current?.assetID) {
                // 导入后 current 可能还没 ready，activate 时拿不到分析；面板出现时补一次。
                if store.analysis == nil { store.loadAnalysis() }
            }
            .onChange(of: store.batchWorking) { _, working in
                // 批量操作（参考图匹配、移除、AI 生成）结束后补一次：这些操作可能换了底图，
                // 区域是跟着画面走的，面板开着却拿着旧结果或空结果都不对。
                if !working, store.analysis == nil, !store.analysisLoading { store.loadAnalysis() }
            }
            if let error = store.analysisError, store.analysis == nil {
                Text("区域识别未完成：\(error)").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("重新识别") { store.loadAnalysis() }.buttonStyle(MatteActionStyle())
            } else if store.analysis == nil && availableRegions.isEmpty {
                // 转圈只表示「真有一次识别在路上」。问过、没在跑、也没有结果时给个重试，
                // 否则一旦哪一步把结果清空了，这里就会永远转下去。
                if store.analysisNeedsRetry {
                    HStack(spacing: 8) {
                        Text("区域识别没有完成。").font(.callout).foregroundStyle(.secondary)
                        Button("重新识别") { store.loadAnalysis() }.buttonStyle(MatteActionStyle())
                    }
                } else {
                    HStack { ProgressView().controlSize(.small); Text("正在识别画面区域…").font(.callout).foregroundStyle(.secondary) }
                }
            } else if availableRegions.isEmpty {
                Text("没有识别到可单独调整的语义区域，可在画面直接点选或使用选区工具。")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                regionChips(selected: nil)
            }
        }
        .padding(13)
        .appleGlassCard(cornerRadius: 14)
    }

    private func regionChips(selected: String?) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(availableRegions, id: \.self) { region in
                let isSelected = selected == region
                let edited = store.current?.parameters.local[region].map({ !$0.isNeutral }) == true
                let tint = Self.regionColor[region] ?? ToolAccent.blue.text
                Button { store.selectLocalRegion(region) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: regionIcon(region))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : tint)
                            .frame(width: 26, height: 26)
                            .background(
                                isSelected ? Color.white.opacity(0.18) : tint.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        Text(regionTitle(region))
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.90))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if edited {
                            Circle().fill(ToolAccent.blue.border).frame(width: 5.5, height: 5.5)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.white.opacity(0.45))
                    }
                    .padding(.horizontal, 10).frame(height: 40).frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ToolAccent.blue.fill)
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06))
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? ToolAccent.blue.border.opacity(0.85) : Color.white.opacity(0.10), lineWidth: 0.8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }.buttonStyle(.plain)
                    .onHover { inside in
                        if inside {
                            store.showLocalOverlay(region)
                        } else if store.overlay == region {
                            store.showLocalOverlay(nil)
                        }
                    }
            }
        }
    }

    private func localSection(_ region: String) -> some View {
        let name = regionTitle(region)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("局部").font(.headline)
                Spacer()
                Button("完成") { store.selectLocalRegion(nil) }.buttonStyle(.borderedProminent)
            }
            regionChips(selected: region)
            HStack {
                Text("只改\(name)，边缘自动过渡。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.showLocalOverlay(store.overlay == region ? nil : region)
                } label: {
                    Label(store.overlay == region ? "隐藏选区" : "显示选区",
                          systemImage: store.overlay == region ? "eye.slash" : "eye")
                }.buttonStyle(MatteActionStyle())
                    .help("显示或隐藏照片上的选区遮罩")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("光线").font(.headline)
                localSlider(region, "曝光", \.exposure, -1...1)
                localSlider(region, "对比", \.contrast, -1...1)
                localSlider(region, "高光", \.highlights, -1...1)
            }.padding(12).background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 10) {
                Text("颜色").font(.headline)
                localSlider(region, "色温", \.temperature, -1...1)
                localSlider(region, "饱和", \.saturation, -1...1)
                localSlider(region, "色相", \.hue, -180...180) { String(format: "%+.0f°", $0) }
            }.padding(12).background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
            localSlider(region, "羽化", \.feather, 0...1, reset: 0.5) { String(format: "%.0f", $0 * 100) }
            HStack {
                Button("重置\(name)") { store.change("重置" + name) { $0.local[region] = nil } }
                    .disabled(store.current?.parameters.local[region] == nil)
                if region.hasPrefix("selection-") {
                    Button(store.savedSelectionUsesCurrentGeometry(region) ? "编辑选区" : "重新圈选") { store.editSavedSelection(region) }
                    Button("删除选区") {
                        store.change("删除" + name) { $0.local[region] = nil; $0.manualMasks[region] = nil }
                        store.selectLocalRegion(nil)
                    }
                }
            }.buttonStyle(MatteActionStyle())
        }
    }

    private func localSlider(_ region: String, _ title: String, _ key: WritableKeyPath<LocalAdjustment, Double>,
                             _ range: ClosedRange<Double>, reset: Double = 0, display: ((Double) -> String)? = nil) -> some View {
        let label = regionTitle(region) + title
        return ValueSlider(title: title, value: Binding(get: {
            store.current?.parameters.local[region]?[keyPath: key] ?? (key == \LocalAdjustment.feather ? 0.5 : 0)
        }, set: { value in
            store.beginEditing(label)
            store.update { $0.local[region, default: LocalAdjustment()][keyPath: key] = value }
        }), range: range, reset: reset, display: display ?? { String(format: "%+.0f", $0 * 100) }, onEnd: store.finishEditing)
    }

    static let regionColor: [String: Color] = [
        "sky": Color(red: 0.43, green: 0.55, blue: 1), "water": Color(red: 0.16, green: 0.75, blue: 0.86),
        "person": Color(red: 0.9, green: 0.39, blue: 0.55), "land": Color(red: 0.86, green: 0.63, blue: 0.24)]
}

/// 参考图：拖进来或点 ＋ 添加，学习颜色与影调；对话里说“照参考图调”也走这里。
struct ReferencePanel: View {
    @Bindable var store: WorkspaceStore
    private var regions: [String] {
        RegionNames.all.filter { store.analysis?.regions[$0]?.available == true }
    }
    private var scopes: [String] {
        let values = regions + ["skin"]
        if store.matchOnly == "all" || values.contains(store.matchOnly) { return values }
        return values + [store.matchOnly]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("参考仿色").font(.headline)
                Spacer()
                Button { store.chooseImport(reference: true) } label: {
                    Label("选择样片…", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.10), lineWidth: 1))
                }.buttonStyle(.plain).help("添加仿色样片")
            }
            if store.references.isEmpty {
                Text("拖入或选择一张喜欢的样片，学习它的颜色与影调。").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(store.references) { reference in
                            VStack(spacing: 3) {
                                LocalPhoto(path: reference.thumbnail, fill: true).frame(width: 76, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(alignment: .topTrailing) { RemoveReferenceButton(store: store, id: reference.id) }
                                Text(store.referenceScopes[reference.id].flatMap { scope in
                                    scope == "all" ? "整张" : "只调" + RegionNames.title(scope)
                                } ?? "整张")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.help(reference.name).contextMenu {
                                Button("整张照片") { store.setReferenceScope(reference.id, "all") }
                                ForEach(scopes, id: \.self) { region in
                                    Button("只调" + RegionNames.title(region)) { store.setReferenceScope(reference.id, region) }
                                }
                                Divider()
                                Button("移除参考") { store.removeReference(reference.id) }
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
                HStack {
                    Picker("学习范围", selection: Binding(get: { store.matchOnly },
                                                          set: { store.setMatchOnly($0) })) {
                        Text("整张照片").tag("all")
                        ForEach(scopes, id: \.self) { Text("只调" + RegionNames.title($0)).tag($0) }
                    }.labelsHidden().accessibilityIdentifier("reference-match-scope")
                    Button("匹配\(store.scopeLabel)") { store.match() }.disabled(store.targets.isEmpty)
                        .accessibilityIdentifier("reference-match-submit")
                }
                Text(store.matchOnly == "skin" ? "匹配脸部肤色，保留原有的明暗和纹理。" : "参考照片提供颜色与影调。").font(.callout).foregroundStyle(.secondary)
                if store.matchOnly != "all", store.analysis != nil, store.analysis?.regions[store.matchOnly]?.available != true {
                    Text("这张照片的\(RegionNames.title(store.matchOnly))区域暂不可匹配。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let photo = store.current, photo.parameters.hasRegionReferenceMatch {
                ValueSlider(title: "强度", value: Binding(get: { store.current?.parameters.matchStrength ?? 1 }, set: { value in
                    store.beginEditing("参考强度"); store.update { $0.matchStrength = value }
                }), range: 0...1, reset: 0.7, display: { String(format: "%.0f", $0 * 100) }, onEnd: store.finishEditing)
                if photo.lookName == "参考匹配", let advice = photo.notes.first(where: { $0.contains("强度") }) {
                    Text(advice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if store.current?.parameters.skinMatch != nil {
                ValueSlider(title: "肤色参考强度", value: Binding(get: {
                    store.current?.parameters.skinMatch?.strength ?? 0.7
                }, set: { value in
                    store.beginEditing("肤色参考强度")
                    store.update { $0.skinMatch?.strength = value }
                }), range: 0...1, reset: 0.7, display: { String(format: "%.0f%%", $0 * 100) }, onEnd: store.finishEditing)
                    .accessibilityIdentifier("skin-reference-strength")
                    .id(ToneControlDestination.skinReference)
            }
        }.dropDestination(for: URL.self) { urls, _ in store.importURLs(urls, reference: true); return true }
    }
}

/// 参考图缩略图右上角的移除按钮。
struct RemoveReferenceButton: View {
    @Bindable var store: WorkspaceStore
    let id: String
    var body: some View {
        Button {
            store.removeReference(id)
        } label: {
            Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .black.opacity(0.6))
        }.buttonStyle(.plain).padding(3).help("移除这张参考图")
    }
}
