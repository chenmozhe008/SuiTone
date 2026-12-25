import SwiftUI

/// 可复用的轻量提示条：当某项本地功能缺少对应模型时，在面板顶部友好引导一键下载。
struct ModelMissingBanner: View {
    @Bindable var store: WorkspaceStore
    let packIds: [String]
    let feature: String

    private var missingPacks: [ModelPackStatus] {
        guard let packs = store.localModels?.packs else { return [] }
        return packIds.compactMap { id in packs.first(where: { $0.id == id && !$0.installed }) }
    }

    var body: some View {
        let missing = missingPacks
        if !missing.isEmpty {
            let totalMb = missing.reduce(0) { $0 + $1.sizeMb }
            let downloading = missing.contains(where: \.downloading)
            let progress = missing.map(\.progress).reduce(0, +) / Double(max(missing.count, 1))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: downloading ? "arrow.down.circle" : "sparkles.rectangle.stack")
                        .foregroundStyle(ToolAccent.blue.text)
                    Text(downloading ? "正在下载「\(feature)」模型…" : "「\(feature)」需要本地模型（约 \(totalMb) MB）")
                        .font(.callout.weight(.semibold))
                }
                if downloading {
                    ProgressView(value: progress).progressViewStyle(.linear)
                    HStack {
                        Text(missing.first(where: \.downloading)?.message ?? "下载中…")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("取消") { store.cancelModelDownload() }
                            .buttonStyle(.borderless).font(.caption)
                    }
                } else {
                    Text("只下载一次，后续版本更新无需重复下载，照片处理完全在本机完成。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("立即下载（约 \(totalMb) MB）") {
                            store.downloadModels(missing.map(\.id))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button("模型管理…") {
                            store.settingsTab = "models"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appleGlassCard(cornerRadius: 12)
        }
    }
}

/// 设置 → 本地模型：统一查看、按需下载、取消或移除各功能本地模型。
struct LocalModelsSettingsView: View {
    @Bindable var store: WorkspaceStore
    @State private var pendingRemovePack: ModelPackStatus?

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 MB" }
        let mb = Double(bytes) / (1024 * 1024)
        if mb >= 1000 { return String(format: "%.2f GB", mb / 1024) }
        return String(format: "%.0f MB", max(mb, 1))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summaryCard
                if let err = store.localModels?.error, !err.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err).font(.callout).foregroundStyle(.orange)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                if let packs = store.localModels?.packs {
                    ForEach(packs) { pack in
                        packCard(pack)
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在读取本地模型状态…").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(16)
                }
            }
            .padding(22)
        }
        .task { await store.refreshModels() }
        .sheet(item: $pendingRemovePack) { pack in
            ConfirmActionDialog(
                icon: "trash",
                title: "移除本地模型「\(pack.title)」？",
                message: "将删除约 \(pack.sizeMb) MB 的本地模型文件以释放磁盘空间，后续使用「\(pack.requiredFor)」时需重新下载。",
                confirmTitle: "移除模型",
                cancel: { pendingRemovePack = nil },
                confirm: {
                    store.deleteModelPack(pack.id)
                    pendingRemovePack = nil
                }
            )
        }
    }

    private var summaryCard: some View {
        let state = store.localModels
        let missing = state?.packs.filter { !$0.installed } ?? []
        let missingMb = missing.reduce(0) { $0 + $1.sizeMb }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state?.bundled == true ? "离线完整包（模型已内置）" : "按需下载本地 AI 模型")
                        .font(.callout.weight(.semibold))
                    Text(state?.bundled == true
                         ? "所有本地模型已打包在应用内，可直接离线使用全部功能。"
                         : "日常调色、对话、筛片、照片直播和云端改图无需下载；只在使用本地消除、智能分区或放大时才需要对应模型。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                if state?.bundled != true {
                    if state?.downloading == true {
                        Button("取消下载") { store.cancelModelDownload() }
                            .buttonStyle(.bordered)
                    } else if !missing.isEmpty {
                        Button("下载全部缺失（约 \(missingMb) MB）") {
                            store.downloadModels(missing.map(\.id))
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Label("已全部就绪", systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
            }
            if let state {
                Divider().opacity(0.4)
                HStack(spacing: 14) {
                    Label("已占用 \(formatBytes(state.installedBytes))", systemImage: "internaldrive")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(state.root)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
            }
        }
        .padding(14)
        .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private func packCard(_ pack: ModelPackStatus) -> some View {
        let bundled = store.localModels?.bundled == true
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(pack.title).font(.callout.weight(.semibold))
                        Text("约 \(pack.sizeMb) MB")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        statusPill(pack)
                    }
                    Text(pack.description)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.78))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("用于：\(pack.requiredFor)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if !bundled {
                    if pack.downloading {
                        Button("取消") { store.cancelModelDownload() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else if pack.installed {
                        Button("移除") { pendingRemovePack = pack }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("下载") { store.downloadModels([pack.id]) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }
            if pack.downloading {
                ProgressView(value: pack.progress).progressViewStyle(.linear)
                HStack {
                    Text(pack.message).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if pack.totalBytes > 0 {
                        Text("\(formatBytes(pack.receivedBytes)) / \(formatBytes(pack.totalBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let err = pack.error, !err.isEmpty {
                Text(err).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(14)
        .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private func statusPill(_ pack: ModelPackStatus) -> some View {
        let (text, color): (String, Color) = {
            if pack.downloading { return ("\(Int(pack.progress * 100))%", ToolAccent.blue.text) }
            if pack.installed { return ("已安装", .green) }
            return ("未下载", .secondary)
        }()
        return Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}
