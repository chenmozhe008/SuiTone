import AppKit
import Foundation

/// 胶片条和网格的筛选：只影响显示，不改照片。
enum PhotoFilter: String, CaseIterable, Identifiable {
    case all, picked, unmarked, excluded
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .picked: "留用"
        case .unmarked: "未标记"
        case .excluded: "排除"
        }
    }
    func matches(_ photo: PhotoRecord) -> Bool {
        switch self {
        case .all: true
        case .picked: photo.starred
        case .unmarked: !photo.starred && !photo.excluded
        case .excluded: photo.excluded
        }
    }
}

/// 同步和粘贴时可以分开带的几组设置。
enum SyncGroup: String, CaseIterable, Identifiable {
    case light, color, look, dehaze, portrait, regions, selection, crop, geometry
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: "光线"
        case .color: "颜色"
        case .look: "风格效果"
        case .dehaze: "去雾"
        case .portrait: "人像"
        case .regions: "分区调整"
        case .selection: "选区调整"
        case .crop: "裁切"
        case .geometry: "旋转与拉直"
        }
    }
    var detail: String {
        switch self {
        case .light: "曝光、对比、高光与滚降、阴影、白色、黑色"
        case .color: "色温、色调、饱和、色彩密度、八色混色、LUT"
        case .look: "分离色调、褪色、质感、风格强度"
        case .dehaze: "不勾选时每张保留自己的去雾强度"
        case .portrait: "肤色保护、磨皮、提亮"
        case .regions: "天空、水面、土地、人物，每张按自己的识别结果生效"
        case .selection: "手动选区只对原来那张的构图准确"
        case .crop: "裁切框按比例套用到每一张"
        case .geometry: "旋转、翻转和拉直角度"
        }
    }
    static let standard: Set<SyncGroup> = [.light, .color, .look, .portrait, .regions]
}

extension AdjustmentParameters {
    mutating func copy(_ group: SyncGroup, from source: AdjustmentParameters) {
        switch group {
        case .light:
            exposure = source.exposure; light = source.light; contrast = source.contrast
            highlights = source.highlights; shadows = source.shadows
            highlightRollOff = source.highlightRollOff; curves = source.curves
            whites = source.whites; blacks = source.blacks; blackWhite = source.blackWhite
        case .color:
            temperature = source.temperature; tint = source.tint
            whiteBalanceVersion = source.whiteBalanceVersion; colorDensity = source.colorDensity; hsl = source.hsl
            lutId = source.lutId; lutStrength = source.lutStrength
            saturation = source.saturation; vibrance = source.vibrance
        case .look:
            shadowHue = source.shadowHue; shadowChroma = source.shadowChroma
            highlightHue = source.highlightHue; highlightChroma = source.highlightChroma
            midtoneHue = source.midtoneHue; midtoneChroma = source.midtoneChroma; colorBalance = source.colorBalance
            fade = source.fade; texture = source.texture
            effectStrength = source.effectStrength; matchStrength = source.matchStrength
        case .dehaze:
            dehazeAmt = source.dehazeAmt; autoDehaze = source.autoDehaze
        case .portrait:
            skinProtect = source.skinProtect; smooth = source.smooth; bright = source.bright
        case .regions:
            water = source.water; waterVar = source.waterVar; skyHue = source.skyHue; autumn = source.autumn
            enabled = source.enabled; regions = source.regions
            let selected = local["selected"]
            local = source.local
            local["selected"] = selected
        case .selection:
            manualMasks = source.manualMasks
            local["selected"] = source.local["selected"]
        case .crop:
            crop = source.crop
        case .geometry:
            rotation = source.rotation; angle = source.angle
            rotationExpanded = source.rotationExpanded; flip = source.flip
        }
    }
}

extension WorkspaceStore {
    var visiblePhotos: [PhotoRecord] { photos.filter(photoFilter.matches) }
    func photoCount(_ filter: PhotoFilter) -> Int { photos.filter(filter.matches).count }

    func setPhotoFilter(_ filter: PhotoFilter) {
        photoFilter = filter
        // 批量操作不得带上切换筛选前勾过、现在看不见的照片。
        selectedIDs.formIntersection(visiblePhotos.map(\.id))
        keepCurrentVisible(near: photos.firstIndex { $0.id == currentID } ?? 0)
    }

    /// 多选时标记整批；否则只标当前这张。排除的照片也要能被标回来。
    private var markedIDs: Set<String> {
        guard let currentID else { return [] }
        return selectedIDs.count > 1 && selectedIDs.contains(currentID) ? selectedIDs : [currentID]
    }

    /// advance：Lightroom 的 Caps Lock 习惯，标完自动跳下一张。多选时不跳。
    func mark(picked: Bool, excluded: Bool, advance: Bool = false) {
        let ids = markedIDs, index = photos.firstIndex { $0.id == currentID } ?? 0
        for i in photos.indices where ids.contains(photos[i].id) {
            photos[i].starred = picked; photos[i].excluded = excluded
        }
        syncAlbum()
        keepCurrentVisible(near: index)
        if advance, ids.count == 1, currentID == ids.first { stepPhoto(1) }
    }

    /// 筛选把当前照片筛掉时，跳到它后面最近的一张，快速筛片时不用再按方向键。
    private func keepCurrentVisible(near index: Int) {
        if let current, photoFilter.matches(current) { return }
        let next = photos[min(index, photos.count)...].first(where: photoFilter.matches) ?? photos.last(where: photoFilter.matches)
        if let next { selectPhoto(next.id, modifiers: []) }
        else if currentID != nil { activate(nil) }
    }

    func synchronize(_ groups: Set<SyncGroup>) {
        guard let source = current else { return }
        apply(source.parameters, look: source.lookName, notes: source.notes, groups: groups, to: targets.filter { $0.id != source.id }, label: "同步设置")
    }

    func copySettings() {
        guard let current else { return }
        finishEditing()
        copiedSettings = CopiedSettings(parameters: current.parameters, look: current.lookName, notes: current.notes)
        status = "已拷贝当前照片的设置"
    }

    func pasteSettings() {
        guard let copied = copiedSettings else { return }
        apply(copied.parameters, look: copied.look, notes: copied.notes, groups: syncGroups, to: targets, label: "粘贴设置")
    }

    private func apply(_ parameters: AdjustmentParameters, look: String, notes: [String], groups: Set<SyncGroup>, to items: [PhotoRecord], label: String) {
        finishEditing()
        guard !items.isEmpty, !groups.isEmpty else { return }
        syncGroups = groups
        UserDefaults.standard.set(groups.map(\.rawValue), forKey: Self.syncGroupsKey)
        let before = capture(items), ids = Set(items.map(\.id))
        // 只带走一部分时风格已经不完整，不能继续显示原来的风格名。
        let wholeLook = [SyncGroup.light, .color, .look].allSatisfy(groups.contains)
        for i in photos.indices where ids.contains(photos[i].id) {
            for group in groups { photos[i].parameters.copy(group, from: parameters) }
            if wholeLook { photos[i].lookName = look; photos[i].notes = notes }
            photos[i].previewPath = nil
        }
        recordChange(label, before: before)
        status = "\(label)：\(items.count) 张"
        refreshGrid()
    }

    static let syncGroupsKey = "syncGroups"
    static func savedSyncGroups() -> Set<SyncGroup> {
        guard let saved = UserDefaults.standard.stringArray(forKey: syncGroupsKey) else { return SyncGroup.standard }
        return Set(saved.compactMap(SyncGroup.init(rawValue:)))
    }
}

struct CopiedSettings {
    var parameters: AdjustmentParameters
    var look: String
    var notes: [String]
}
