import AppKit
import SwiftUI

/// 左栏：导入过的图集。
struct LibrarySidebar: View {
    @Bindable var store: WorkspaceStore
    @State private var renamingID: String?
    @State private var draftTitle = ""
    @State private var hoveredAlbumID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                albumsSection
            }.padding(.bottom, 10)
        }
        .background(Color(white: 0.125))
        .alert("重命名图集", isPresented: Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })) {
            TextField("名称", text: $draftTitle)
            Button("保存") { if let id = renamingID { store.renameAlbum(id, to: draftTitle) }; renamingID = nil }
            Button("取消", role: .cancel) { renamingID = nil }
        }
    }

    private var albumsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("图集").font(.headline).foregroundStyle(.secondary)
                Spacer()
                Button { store.startFreshWorkspace() } label: { Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 32, height: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("新建图集").accessibilityLabel("新建图集")
                    .disabled(store.controlsBlocked)
            }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)

            if store.albums.isEmpty {
                Text("暂无图集。导入照片后会自动建立一条记录。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            } else {
                ForEach(store.albums) { album in albumRow(album) }
            }
        }
    }

    private func albumRow(_ album: LibraryAlbum) -> some View {
        let isCurrent = album.id == store.currentAlbumID
        let isHovered = hoveredAlbumID == album.id
        let allMissing = !album.photos.isEmpty && album.photos.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
        let subtitle: String = {
            if album.photos.isEmpty { return "空图集" }
            if allMissing { return "\(album.photos.count) 张 · 原图不在原位置" }
            return "\(album.photos.count) 张 · \(album.updatedAt.formatted(.relative(presentation: .named)))"
        }()

        return HStack(spacing: 4) {
            Button { store.openAlbum(album) } label: {
                HStack(spacing: 8) {
                    LocalPhoto(path: album.cover ?? "", fill: true)
                        .frame(width: 44, height: 31)
                        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album.title)
                            .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                            .foregroundStyle(Color.white.opacity(isCurrent ? 0.96 : 0.86))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("图集 \(album.title)，\(album.photos.count) 张")

            if isHovered {
                Button { store.requestRemoveAlbum(album) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("从列表移除此图集（不删除原图）")
                .accessibilityLabel("移除图集 \(album.title)")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(
            isCurrent
                ? Color.white.opacity(0.14)
                : (isHovered ? Color.white.opacity(0.06) : Color.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, 4)
        .onHover { inside in hoveredAlbumID = inside ? album.id : (hoveredAlbumID == album.id ? nil : hoveredAlbumID) }
        .contextMenu {
            Button("打开") { store.openAlbum(album) }
            Button("重命名…") { draftTitle = album.title; renamingID = album.id }
            Button("在访达中显示") {
                if let first = album.photos.first { NSWorkspace.shared.selectFile(first.path, inFileViewerRootedAtPath: "") }
            }
            Divider()
            Button("移除此图集…", role: .destructive) { store.requestRemoveAlbum(album) }
        }
    }

}
