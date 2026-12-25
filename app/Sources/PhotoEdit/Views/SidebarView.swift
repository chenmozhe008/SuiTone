import SwiftUI

struct FilmstripView: View {
    @Bindable var store: WorkspaceStore
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { store.filmstripCollapsed.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.filmstripCollapsed ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                    Text(store.filmstripCollapsed ? "展开胶片条" : "收起")
                }
            }.buttonStyle(MatteActionStyle()).help(store.filmstripCollapsed ? "展开底部胶片条" : "收起胶片条，放大照片视野")
            if store.targets.count > 1 {
                Text("已选 \(store.targets.count) 张").fontWeight(.semibold)
                Button("同步…") { store.showSyncOptions = true }.buttonStyle(MatteActionStyle()).disabled(store.controlsBlocked)
                    .help("选择要带给其余所选照片的设置（⇧⌘S）")
                Button("匹配曝光") { store.matchExposure() }.buttonStyle(MatteActionStyle()).disabled(store.controlsBlocked)
                    .help("以当前照片为参照，拉齐所选照片的曝光")
                Button("移除所选…") { store.requestRemoveSelectedPhotos() }.buttonStyle(MatteActionStyle()).disabled(store.controlsBlocked || store.chatting)
                    .help("从当前图集移除所选照片（保留原文件，⌘⌫）")
            } else {
                Text("当前 1 张").foregroundStyle(.secondary)
            }
            Spacer(minLength: 10)
            Button("筛片建议…") { store.showCull = true }.buttonStyle(MatteActionStyle()).disabled(store.controlsBlocked || store.photos.count < 2)
                .help("查闭眼、虚焦和连拍，你确认后再标记")
            if !store.photoLiveReview.isEmpty {
                Button("待复核 \(store.photoLiveReview.count)") { store.showPhotoLiveReview = true }
                    .buttonStyle(.link).layoutPriority(1)
            }
            PhotoFilterBar(store: store)
        }.font(.system(size: 12.5)).padding(.horizontal, 14).frame(height: 36)
        if !store.filmstripCollapsed {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(store.visiblePhotos) { photo in
                        Button { store.selectPhoto(photo.id, modifiers: NSEvent.modifierFlags) } label: {
                            VStack(spacing: 5) {
                                Group {
                                    if photo.isMissing { MissingPhotoView(name: photo.imported.name, compact: true) }
                                    else { LocalPhoto(path: store.showOriginal ? photo.imported.thumbnail : photo.previewPath ?? photo.imported.thumbnail, fill: true) }
                                }
                                    .frame(width: 112, height: 76)
                                    .background(Color(white: 0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(photo.id == store.currentID ? Color(white: 0.92) : store.targets.contains(where: { $0.id == photo.id }) ? Color(white: 0.55) : .clear, lineWidth: 2))
                                    .overlay(alignment: .topLeading) {
                                        if store.targets.count > 1 && store.targets.contains(where: { $0.id == photo.id }) {
                                            Image(systemName: "checkmark.circle.fill").font(.callout).foregroundStyle(.white, Color(red: 0.36, green: 0.55, blue: 1)).padding(4)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        PhotoMarkBadge(photo: photo).padding(4)
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        PhotoEditBadge(photo: photo).padding(4)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if photo.aiGenerated {
                                            HStack(spacing: 2) {
                                                Image(systemName: "sparkles").font(.system(size: 7, weight: .bold))
                                                Text("AI").font(.system(size: 8, weight: .bold))
                                            }
                                            .foregroundStyle(.white).padding(.horizontal, 4).padding(.vertical, 2)
                                            .background(Color(red: 0.5, green: 0.3, blue: 0.95), in: Capsule())
                                            .padding(4)
                                        }
                                    }

                                Text(photo.imported.name).font(.system(size: 10)).lineLimit(1)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .foregroundStyle(photo.id == store.currentID ? .primary : .secondary)
                            }.frame(width: 112).opacity(photo.excluded ? 0.35 : 1)
                        }.buttonStyle(.plain)
                            .id(photo.id)
                            .accessibilityLabel(photo.imported.name)
                            .accessibilityValue(store.selectedIDs.contains(photo.id) ? "已选择" : "")
                            .contextMenu {
                                Button("单张查看") { store.activate(photo.id); store.grid = false }
                                PhotoMarkMenu(store: store, photo: photo)
                                if photo.imported.similarTo != nil { Text("有构图相似的照片") }
                            }
                    }
                    Button { store.chooseImport() } label: {
                        Image(systemName: "plus").font(.title2.weight(.ultraLight))
                            .frame(width: 72, height: 76).background(Color(white: 0.17))
                    }.buttonStyle(.plain).disabled(store.controlsBlocked).help("添加照片")
                }.padding(.horizontal, 18).padding(.top, 12)
            }.scrollIndicators(.hidden)
                .onChange(of: store.currentID) { _, id in if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } } }
        }
        }
        }.background(Color(white: 0.12))
    }
}

/// 留用／排除的小角标，胶片条和网格共用。
struct PhotoMarkBadge: View {
    let photo: PhotoRecord
    var body: some View {
        if photo.starred || photo.excluded {
            Image(systemName: photo.starred ? "flag.fill" : "xmark")
                .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityLabel(photo.starred ? "留用" : "排除")
        }
    }
}

/// Lightroom 同款极简角标：只对调过色或裁切过的照片在右下角显示小图标，原图保持干净。
struct PhotoEditBadge: View {
    let photo: PhotoRecord
    var body: some View {
        let colorEdited = photo.parameters.hasColorAdjustments
        let cropped = photo.parameters.hasGeometry
        if colorEdited || cropped {
            HStack(spacing: 3) {
                if colorEdited {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 9, weight: .semibold))
                }
                if cropped {
                    Image(systemName: "crop").font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel(colorEdited ? "已调色" : "已裁切")
        }
    }
}

struct PhotoMarkMenu: View {
    let store: WorkspaceStore
    let photo: PhotoRecord
    /// 右键点的是所选之外的照片时，只标这一张。
    private func mark(picked: Bool, excluded: Bool) {
        if !store.selectedIDs.contains(photo.id) { store.selectPhoto(photo.id, modifiers: []) }
        store.mark(picked: picked, excluded: excluded)
    }
    var body: some View {
        let removeSelectedBatch = store.selectedIDs.count > 1 && store.selectedIDs.contains(photo.id)
        Button("留用（P）") { mark(picked: true, excluded: false) }
        Button("排除（X）") { mark(picked: false, excluded: true) }
        Button("取消标记（U）") { mark(picked: false, excluded: false) }
        Divider()
        Button(removeSelectedBatch ? "从图集移除所选 \(store.selectedIDs.count) 张…" : "从图集移除（保留原文件）…", role: .destructive) {
            if removeSelectedBatch { store.requestRemoveSelectedPhotos() }
            else { store.requestRemovePhotos([photo.id]) }
        }
            .disabled(store.controlsBlocked || store.chatting)
    }
}

struct PhotoFilterBar: View {
    @Bindable var store: WorkspaceStore
    var body: some View {
        HStack(spacing: 2) {
            ForEach(PhotoFilter.allCases) { filter in
                filterChip(filter)
            }
        }
        .padding(3)
        .appleGlassCapsule()
        .help("P 留用，X 排除，U 取消标记")
    }

    private func filterChip(_ filter: PhotoFilter) -> some View {
        let on = store.photoFilter == filter
        let title = "\(filter.title) \(store.photoCount(filter))"
        let fg: Color = on ? .white : Color.white.opacity(0.68)
        let bg: Color = on ? Color.white.opacity(0.22) : .clear
        let weight: Font.Weight = on ? .semibold : .medium
        return Button { store.setPhotoFilter(filter) } label: {
            Text(title)
                .font(.system(size: 11.5, weight: weight))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .frame(height: 22)
                .foregroundStyle(fg)
                .background(bg, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
