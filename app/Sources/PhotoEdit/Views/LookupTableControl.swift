import SwiftUI
import UniformTypeIdentifiers

struct LookupTable: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var size: Int
}

extension WorkspaceStore {
    func savedLookupTables() async throws -> [LookupTable] {
        struct Collection: Decodable { var cubes: [LookupTable] }
        let result: Collection = try await engine.request("lut-list")
        return result.cubes
    }

    /// 读取和校验可能较慢。文件可以留在本机，但不得落到另一张图或另一版调整。
    func importLookupTable(_ url: URL, expected photo: PhotoRecord) async throws -> LookupTable {
        try checkLookupTableTarget(photo)
        guard url.isFileURL, url.pathExtension.lowercased() == "cube" else {
            throw EngineError(message: "请先选中一张照片，再导入 .cube 文件")
        }
        let result: LookupTable = try await engine.request("lut-import", body: ["path": url.path])
        try applyLookupTable(result, expected: photo)
        return result
    }

    func selectLookupTable(_ table: LookupTable, expected photo: PhotoRecord) async throws {
        try checkLookupTableTarget(photo)
        struct Validated: Decodable { var size: Int }
        let validated: Validated = try await engine.request("lut-validate", body: ["id": table.id])
        guard validated.size == table.size else { throw EngineError(message: "请重新导入这份 LUT") }
        try applyLookupTable(table, expected: photo)
    }

    private func checkLookupTableTarget(_ photo: PhotoRecord) throws {
        guard !Task.isCancelled, !toneControlsBlocked, photo.ready, current?.ready == true,
              currentID == photo.id, current?.snapshot == photo.snapshot,
              targets.contains(where: { $0.id == photo.id }), scopedLayerID == nil,
              localRegion == nil, portraitEditingPhotoID == nil else {
            throw EngineError(message: "当前照片或调整已变化，未应用 LUT。可从颜色中重新选择。")
        }
    }

    func applyLookupTable(_ table: LookupTable?, expected photo: PhotoRecord) throws {
        try checkLookupTableTarget(photo)
        finishEditing()
        change(table == nil ? "移除 LUT" : "应用 LUT") {
            $0.lutId = table?.id ?? ""
            $0.lutStrength = 1
            if table != nil { $0.enabled["color"] = true }
        }
        status = table == nil ? "已移除当前照片的 LUT" : "已应用到当前照片，可撤销"
    }
}

/// 只在用户展开「颜色」后出现。下拉菜单复用已校验的本机副本，配方只保存编号。
struct LookupTableControl: View {
    @Bindable var store: WorkspaceStore
    @State private var saved: [LookupTable] = []
    @State private var loading = false
    @State private var listRevision = 0
    @State private var failure: String?

    private var active: String { store.current?.parameters.lutId ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("三维 LUT (.cube)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.90))
            HStack(spacing: 8) {
                Menu {
                    if !active.isEmpty {
                        Button("移除当前 LUT") {
                            guard let photo = store.current else { return }
                            do { try store.applyLookupTable(nil, expected: photo); failure = nil }
                            catch { failure = error.localizedDescription }
                        }
                        Divider()
                    }
                    ForEach(saved) { table in
                        Button {
                            guard let target = store.current else { return }
                            run { try await store.selectLookupTable(table, expected: target) }
                        } label: {
                            let duplicate = saved.contains { $0.name == table.name && $0.id != table.id }
                            let suffix = duplicate ? " · " + String(table.id.prefix(6)) : ""
                            let caption = "\(table.name) · \(table.size)³" + suffix
                            if active == table.id { Label(caption, systemImage: "checkmark") }
                            else { Text(caption) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(saved.first { $0.id == active }?.name ?? (active.isEmpty ? "不使用 LUT" : "未找到原 LUT"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle((saved.isEmpty && active.isEmpty) ? Color(white: 0.48) : Color.white.opacity(0.88))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(white: 0.56))
                    }
                    .padding(.horizontal, 10).frame(height: 28).frame(maxWidth: .infinity)
                    .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 6.5))
                    .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(Color.white.opacity(0.09), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .disabled(saved.isEmpty && active.isEmpty)
                .frame(maxWidth: .infinity)

                if loading { ProgressView().controlSize(.small) }

                Button {
                    guard let target = store.current else { return }
                    let panel = NSOpenPanel()
                    panel.title = "为当前照片导入三维 LUT"
                    panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
                    panel.allowsMultipleSelection = false
                    panel.canChooseDirectories = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    run { _ = try await store.importLookupTable(url, expected: target) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 11, weight: .medium))
                        Text("导入 LUT…").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.90))
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 6.5))
                    .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(Color.white.opacity(0.11), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("import-cube")
            }.disabled(loading).help("从 .cube 文件导入。仅应用于当前照片，之后可在其他照片上复用。")
            if let failure { Text(failure).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if !active.isEmpty {
                ValueSlider(title: "LUT 强度", value: Binding(
                    get: { store.current?.parameters.lutStrength ?? 1 },
                    set: { value in
                        store.beginEditing("LUT 强度"); store.update { $0.lutStrength = value }
                    }), range: 0...1, reset: 1, display: { String(format: "%.0f%%", $0 * 100) }, onEnd: store.finishEditing)
            }
            if store.targets.count > 1 {
                Text("LUT 只应用到当前照片。要用于多张，请同步「颜色」。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await reload() }
        .onChange(of: store.currentID) { _, _ in failure = nil }
    }

    private func reload() async {
        listRevision += 1
        let request = listRevision
        do {
            let latest = try await store.savedLookupTables()
            if !Task.isCancelled, request == listRevision { saved = latest }
        } catch {
            if !Task.isCancelled, request == listRevision { failure = error.localizedDescription }
        }
    }

    private func run(_ perform: @MainActor @escaping () async throws -> Void) {
        guard !loading else { return }
        loading = true; failure = nil
        Task { @MainActor in
            defer { loading = false }
            do { try await perform() }
            catch { failure = error.localizedDescription }
            await reload()
        }
    }
}
