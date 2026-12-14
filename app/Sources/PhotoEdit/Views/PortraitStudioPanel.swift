import SwiftUI

/// Optional portrait controls, never assigns a person a demographic label.
struct PortraitStudioPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var open = false
    @State private var profile = "自定"
    @State private var personPreset = "不区分人群"
    @State private var zones: [String: Double] = [:]
    @State private var shape: [String: Double] = [:]
    @State private var studioError: String?
    @State private var working = false
    @State private var proof: Proof?
    @State private var showProof = false

    private struct Proof: Decodable {
        let path: String
        let faces: Int
        let notes: [String]
    }

    private var source: PhotoRecord? { store.current }
    private var hasEdits: Bool { (Array(zones.values) + Array(shape.values)).contains { $0 > 0.005 } }
    private var canPrepare: Bool {
        source?.isMissing == false && !store.controlsBlocked && !store.chatting && store.scopedLayer == nil
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 10) {
                Text("只修画面中最大的脸。先看效果，再采用。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("人像模板", selection: $personPreset) {
                    ForEach(["不区分人群", "成年女", "成年男", "儿童", "长者"], id: \.self) { Text($0) }
                }.onChange(of: personPreset) { _, value in
                    // These are user-chosen starting values, not estimates about the photo.
                    let starts: [String: [String: Double]] = [
                        "成年女": ["smooth": 0.35, "spots": 0.24, "under_eye": 0.14],
                        "成年男": ["smooth": 0.24, "spots": 0.20, "shine": 0.20],
                        "儿童": ["smooth": 0.10, "spots": 0.12],
                        "长者": ["smooth": 0.19, "spots": 0.15, "under_eye": 0.13],
                    ]
                    if let start = starts[value] {
                        zones = start
                        shape = [:]
                        profile = "自定"
                    }
                }
                Text("模板可手选，随心不会推断照片里人物的年龄或性别。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("精修强度", selection: $profile) {
                    ForEach(["自定", "保留自然纹理", "轻柔匀肤", "细致精修"], id: \.self) { Text($0) }
                }.onChange(of: profile) { _, value in
                    let defaults: [String: [String: Double]] = [
                        "保留自然纹理": ["smooth": 0.22, "spots": 0.12],
                        "轻柔匀肤": ["smooth": 0.38, "spots": 0.20, "shine": 0.15],
                        "细致精修": ["smooth": 0.55, "spots": 0.37, "under_eye": 0.24, "folds": 0.18],
                    ]
                    if let recipe = defaults[value] { zones = recipe }
                }
                ForEach([("smooth","匀肤保纹理"),("spots","淡化瑕疵"),("under_eye","眼袋与黑眼圈"),
                         ("folds","柔化法令纹"),("shine","降低油光"),("eye","亮眼"),("teeth","淡化牙齿泛黄")], id: \.0) { row in
                    slider(row.1, key: row.0, values: $zones)
                }
                Divider()
                Text("轻微塑形").font(.subheadline.weight(.medium))
                ForEach([("slim","轻收脸颊"),("chin","微收下颌"),("eye","微调眼型")], id: \.0) { row in
                    slider(row.1, key: row.0, values: $shape)
                }
                Button("预览本机精修", action: prepare).buttonStyle(.borderedProminent)
                    .disabled(working || !canPrepare || !hasEdits)
                if let studioError { Text(studioError).font(.caption).foregroundStyle(.secondary) }
            }.padding(.top, 10)
        } label: {
            Text("本机细节与塑形").font(.subheadline.weight(.semibold))
        }
        .onChange(of: source?.id) { _, _ in
            showProof = false; proof = nil; zones = [:]; shape = [:]; profile = "自定"; personPreset = "不区分人群"; studioError = nil
        }
        .sheet(isPresented: $showProof) {
            if let proof {
                VStack(alignment: .leading, spacing: 12) {
                    Text("本机精修预览").font(.headline)
                    LocalPhoto(path: proof.path).frame(minWidth: 520, minHeight: 380)
                    Text(proof.notes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("取消") { showProof = false; self.proof = nil }
                            .keyboardShortcut(.cancelAction)
                        Button("采用为新版本", action: apply).buttonStyle(.borderedProminent).disabled(working)
                    }
                }.padding(18)
            }
        }
    }

    private func slider(_ title: String, key: String, values: Binding<[String: Double]>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout).frame(width: 95, alignment: .leading)
            ProSliderTrack(value: Binding(get: { values.wrappedValue[key] ?? 0 },
                                          set: { values.wrappedValue[key] = $0 }), range: 0...1, title: title, reset: 0, onEnd: {})
                .accessibilityLabel(title)
            Text("\(Int(((values.wrappedValue[key] ?? 0) * 100).rounded()))%")
                .font(.caption.monospacedDigit()).frame(width: 40)
        }
    }

    @State private var photoAtProof: PhotoRecord?
    private func prepare() {
        guard let photo = source, canPrepare, !working else { return }
        let intendedZones = zones, intendedShape = shape
        working = true
        studioError = nil
        Task {
            defer { working = false }
            do {
                let result: Proof = try await store.engine.request("portrait-studio", body: [
                    "id": photo.assetID, "params": try EngineClient.object(photo.parameters),
                    "quality": try EngineClient.object(photo.quality),
                    "zones": intendedZones, "shape": intendedShape
                ])
                guard store.current?.id == photo.id, store.current?.snapshot == photo.snapshot else {
                    studioError = "照片已切换或修改，本次预览未采用。"; return
                }
                photoAtProof = photo
                proof = result
                showProof = true
            } catch { studioError = error.localizedDescription }
        }
    }

    private func apply() {
        guard let proof, let photo = photoAtProof, !working,
              store.current?.id == photo.id, store.current?.snapshot == photo.snapshot else {
            showProof = false; studioError = "照片已修改，请重新预览。"; return
        }
        working = true
        Task {
            defer { working = false; showProof = false; self.proof = nil }
            do {
                var revised = try await store.prepareOperation(.generated(path: proof.path), on: photo)
                revised.lookName = "本机人像精修"
                revised.notes = proof.notes
                guard store.current?.id == photo.id, store.commitPrepared(revised, expected: photo.snapshot) else {
                    studioError = "照片已修改，本次没有应用。"; return
                }
                store.recordChange("本机人像精修", before: [photo.id: photo.snapshot])
            } catch { studioError = error.localizedDescription }
        }
    }
}
