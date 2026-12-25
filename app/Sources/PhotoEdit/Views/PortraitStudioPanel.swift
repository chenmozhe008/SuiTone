import SwiftUI

/// 本机人像细节与塑形（方案 A：全无损参数，实时调节、自动保存与导出，无缝支持 ⌘Z / ⇧⌘Z 与复原）。
struct PortraitStudioPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var open = false
    @State private var profile = "自定"
    @State private var personPreset = "不区分人群"

    private var source: PhotoRecord? { store.current }
    private var zones: [String: Double] { source?.parameters.portraitZones ?? [:] }
    private var shape: [String: Double] { source?.parameters.portraitShape ?? [:] }
    private var hasEdits: Bool {
        zones.values.contains { $0 > 0.005 } || shape.values.contains { $0 > 0.005 }
    }
    private var canEdit: Bool {
        source?.isMissing == false && !store.controlsBlocked && !store.chatting && store.scopedLayer == nil
    }

    private var headerRow: some View {
        let showingFaceZone = store.portraitStudioOverlayPath != nil
        let subtitle: String = hasEdits ? "实时无损预览" : "只修画面中最大的脸 · 实时无损"
        let subtitleColor: Color = hasEdits ? ToolAccent.blue.text : Color.secondary
        let eyeFill: AnyShapeStyle = showingFaceZone ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.white.opacity(0.06))
        let eyeStroke: Color = showingFaceZone ? ToolAccent.blue.border.opacity(0.75) : Color.white.opacity(0.10)
        return HStack(spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { open.toggle() }
                if open { store.warmPortraitStudio() }
                else { store.portraitStudioOverlayPath = nil }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.rays")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ToolAccent.ai.text)
                        .frame(width: 26, height: 26)
                        .background(ToolAccent.ai.text.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本机细节与塑形").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(subtitleColor).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Button(action: toggleFaceZoneOverlay) {
                    Image(systemName: showingFaceZone ? "eye.fill" : "eye")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(showingFaceZone ? ToolAccent.blue.text : Color.white.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .background(eyeFill, in: Circle())
                        .overlay(Circle().strokeBorder(eyeStroke, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(!canEdit)
                .help(showingFaceZone ? "隐藏本机精修面部作用区" : "查看本机精修锁定的面部作用区（拖动滑块时自动隐去）")
            }

            if hasEdits {
                Button("复位") {
                    resetStudio()
                }
                .buttonStyle(MatteActionStyle())
                .help("将本机细节与塑形所有滑块归零（可 ⌘Z 撤销）")
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) { open.toggle() }
                if open { store.warmPortraitStudio() }
                else { store.portraitStudioOverlayPath = nil }
            } label: {
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.56))
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow

            if open {
                VStack(alignment: .leading, spacing: 11) {
                    AppleHairline().padding(.top, 2)

                    HStack(spacing: 8) {
                        Text("人像模板").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.76))
                        Spacer(minLength: 4)
                        Menu {
                            ForEach(["不区分人群", "成年女", "成年男", "儿童", "长者"], id: \.self) { item in
                                Button(item) { selectPersonPreset(item) }
                            }
                        } label: {
                            glassMenuChip(personPreset)
                        }
                        .buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }

                    HStack(spacing: 8) {
                        Text("精修强度").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.76))
                        Spacer(minLength: 4)
                        Menu {
                            ForEach(["自定", "保留自然纹理", "轻柔匀肤", "细致精修"], id: \.self) { item in
                                Button(item) { selectProfile(item) }
                            }
                        } label: {
                            glassMenuChip(profile)
                        }
                        .buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }

                    Text("模板可手选，不会自动推断年龄或性别。")
                        .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.48))

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach([("smooth","匀肤保纹理"),("spots","淡化瑕疵"),("under_eye","眼袋黑眼圈"),
                                 ("folds","柔化法令纹"),("shine","降低油光"),("eye","亮眼"),("teeth","牙齿净白")], id: \.0) { row in
                            zoneSlider(row.1, key: row.0)
                        }
                    }

                    AppleHairline()

                    VStack(alignment: .leading, spacing: 7) {
                        Text("轻微塑形").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.84))
                        ForEach([("slim","轻收脸颊"),("chin","微收下颌"),("eye","微调眼型")], id: \.0) { row in
                            shapeSlider(row.1, key: row.0)
                        }
                    }

                    if let studioError = store.portraitStudioError {
                        Text(studioError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 10)
                .disabled(!canEdit)
            }
        }
        .padding(13)
        .appleGlassCard(cornerRadius: 14)
        .onAppear {
            if hasEdits { open = true }
            if open { store.warmPortraitStudio() }
        }
        .onChange(of: source?.id) { _, _ in
            profile = "自定"; personPreset = "不区分人群"
            store.portraitStudioOverlayPath = nil
            store.portraitStudioError = nil
            if hasEdits { open = true }
            if open { store.warmPortraitStudio() }
        }
        .onDisappear {
            store.portraitStudioOverlayPath = nil
        }
    }

    private func toggleFaceZoneOverlay() {
        if store.portraitStudioOverlayPath != nil {
            store.portraitStudioOverlayPath = nil
            return
        }
        guard let photo = source, canEdit else { return }
        if !store.overlay.isEmpty { store.showLocalOverlay(nil) }
        store.portraitStudioError = nil
        Task {
            do {
                struct OverlayOut: Decodable { let path: String }
                let out: OverlayOut = try await store.engine.request("portrait-studio-overlay", body: [
                    "id": photo.assetID,
                    "params": try EngineClient.object(photo.parameters),
                    "quality": try EngineClient.object(photo.quality),
                ])
                guard store.current?.id == photo.id, store.inspectorTab == "adjust" else { return }
                store.portraitStudioOverlayPath = out.path
            } catch {
                store.portraitStudioError = error.localizedDescription
            }
        }
    }

    private func resetStudio() {
        store.finishEditing()
        store.portraitStudioOverlayPath = nil
        store.portraitStudioError = nil
        profile = "自定"
        personPreset = "不区分人群"
        store.change("复位本机人像精修") {
            $0.portraitZones = [:]
            $0.portraitShape = [:]
        }
    }

    private func selectPersonPreset(_ value: String) {
        store.finishEditing()
        store.portraitStudioOverlayPath = nil
        personPreset = value
        let starts: [String: [String: Double]] = [
            "成年女": ["smooth": 0.35, "spots": 0.24, "under_eye": 0.14],
            "成年男": ["smooth": 0.24, "spots": 0.20, "shine": 0.20],
            "儿童": ["smooth": 0.10, "spots": 0.12],
            "长者": ["smooth": 0.19, "spots": 0.15, "under_eye": 0.13],
        ]
        if let start = starts[value] {
            profile = "自定"
            store.change("人像模板：\(value)") {
                $0.portraitZones = start
                $0.portraitShape = [:]
            }
        } else {
            resetStudio()
        }
    }

    private func selectProfile(_ value: String) {
        store.finishEditing()
        store.portraitStudioOverlayPath = nil
        profile = value
        let defaults: [String: [String: Double]] = [
            "保留自然纹理": ["smooth": 0.22, "spots": 0.12],
            "轻柔匀肤": ["smooth": 0.38, "spots": 0.20, "shine": 0.15],
            "细致精修": ["smooth": 0.55, "spots": 0.37, "under_eye": 0.24, "folds": 0.18],
        ]
        if let recipe = defaults[value] {
            store.change("精修强度：\(value)") {
                $0.portraitZones = recipe
            }
        }
    }

    private func glassMenuChip(_ title: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.90))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .appleGlassCapsule(interactive: true)
        .contentShape(Capsule())
    }

    private func zoneSlider(_ title: String, key: String) -> some View {
        sliderRow(title,
                  get: { store.current?.parameters.portraitZones[key] ?? 0 },
                  set: { val in
                      store.update {
                          if val > 0.005 { $0.portraitZones[key] = val } else { $0.portraitZones.removeValue(forKey: key) }
                      }
                  })
    }

    private func shapeSlider(_ title: String, key: String) -> some View {
        sliderRow(title,
                  get: { store.current?.parameters.portraitShape[key] ?? 0 },
                  set: { val in
                      store.update {
                          if val > 0.005 { $0.portraitShape[key] = val } else { $0.portraitShape.removeValue(forKey: key) }
                      }
                  })
    }

    private func sliderRow(_ title: String, get: @escaping () -> Double, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)
                .frame(width: 74, alignment: .leading)
                .onTapGesture(count: 2) {
                    if store.portraitStudioOverlayPath != nil { store.portraitStudioOverlayPath = nil }
                    store.beginEditing("复位\(title)")
                    set(0)
                    store.finishEditing()
                }
                .help("双击复位「\(title)」")
            ProSliderTrack(value: Binding(get: get, set: { newValue in
                if store.portraitStudioOverlayPath != nil { store.portraitStudioOverlayPath = nil }
                profile = "自定"
                store.beginEditing(title)
                set(newValue)
            }), range: 0...1, title: title, reset: 0, onEnd: store.finishEditing)
            .accessibilityLabel(title)
            Text("\(Int((get() * 100).rounded()))%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.56))
                .lineLimit(1)
                .frame(width: 40, alignment: .trailing)
        }
    }
}
