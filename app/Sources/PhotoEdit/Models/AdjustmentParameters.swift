import Foundation

struct RegionAdjustment: Codable, Equatable, Sendable {
    var mean: [Double]
    var sourceMean: [Double]
    var chromaScale: [Double]
    var lumaX: [Double]
    var lumaY: [Double]
    var referenceLumaMean: Double
    var strength: Double
    var referenceCount: Int
}

struct SkinReferenceAdjustment: Codable, Equatable, Sendable {
    var aShift: Double
    var bShift: Double
    var strength: Double
    var geometry: GeometryAdjustment?
}

/// 某个区域（天空、水面、地面、人物）的局部光线和颜色；数值含义与引擎 grade.LOCAL_FIELDS 一致。
struct LocalAdjustment: Codable, Equatable, Sendable {
    var exposure = 0.0
    var contrast = 0.0
    var highlights = 0.0
    var temperature = 0.0
    var saturation = 0.0
    var hue = 0.0
    var feather = 0.5

    init() {}
    enum CodingKeys: String, CodingKey { case exposure, contrast, highlights, temperature, saturation, hue, feather }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? 0.5
    }
    var isNeutral: Bool { [exposure, contrast, highlights, temperature, saturation, hue].allSatisfy { $0 == 0 } }
}

struct AdjustmentParameters: Codable, Equatable, Sendable {
    var water: [Double] = [54, -17, -7]
    var waterVar = 0.6
    var dehazeAmt = 0.0
    var autoDehaze: Bool? = false
    var skyHue = -100.0
    var autumn = 0.25
    var blackWhite = 0.0
    var contrast = 0.0
    var exposure = 0.0
    var saturation = 1.0
    var temperature = 0.0
    var tint = 0.0
    /// 新照片采用线性白平衡；没有记录版本的旧调整按原来的 Lab 计算。
    var whiteBalanceVersion = 2
    var colorDensity = 0.0
    var highlightRollOff = 0.0
    var lutId = ""
    var lutStrength = 1.0
    var highlights = 0.0
    var shadows = 0.0
    var effectStrength = 1.0
    var shadowHue = -160.0
    var shadowChroma = 0.0
    var highlightHue = 65.0
    var highlightChroma = 0.0
    var midtoneHue = 0.0
    var midtoneChroma = 0.0
    var colorBalance = 0.0
    var clarity = 0.0
    var curves: [String: [[Double]]] = [:]
    var sharpenAmount = 0.0
    var sharpenRadius = 1.0
    var sharpenDetail = 0.25
    var sharpenMask = 0.0
    var fade = 0.0
    var skinProtect = true
    var smooth = 0.0
    var bright = 0.0
    var faceLight = 0.0
    var skinDeyellow = 0.0
    var skinRosy = 0.0
    var skinSpotFade = 0.0
    var groupFaceBalance = 0.0
    var portraitZones: [String: Double] = [:]
    var portraitShape: [String: Double] = [:]
    var matchStrength = 1.0
    var skinMatch: SkinReferenceAdjustment?
    var whites = 0.0
    var blacks = 0.0
    var light = 0.0
    var vibrance = 0.0
    var texture = 0.0
    var hsl: [String: [String: Double]] = [:]
    var enabled: [String: Bool] = ["water":false,"sky":false,"land":false]
    var regions: [String: RegionAdjustment] = [:]
    var local: [String: LocalAdjustment] = [:]
    var manualMasks: [String: RemovalOperation] = [:]
    /// 几何调整：旋转（90 的整数倍）、拉直角度、翻转、裁切范围（0–1 比例）
    var rotation = 0.0
    var angle = 0.0
    var rotationExpanded = false
    var flip = ""
    var crop: [Double]? = nil
    var hasGeometry: Bool {
        (Int(rotation) % 360 != 0) || abs(angle) >= 0.01 || !flip.isEmpty || crop != nil
    }
    var geometryAdjustment: GeometryAdjustment {
        GeometryAdjustment(rotation: rotation, angle: angle, rotationExpanded: rotationExpanded, flip: flip, crop: crop)
    }
    var hasColorAdjustments: Bool {
        var clean = self
        clean.rotation = 0; clean.angle = 0; clean.flip = ""; clean.crop = nil; clean.rotationExpanded = false
        clean.whiteBalanceVersion = 2
        return clean != AdjustmentParameters()
    }
    var isOriginalLook: Bool {
        var clean = self
        clean.whiteBalanceVersion = 2
        return clean == AdjustmentParameters()
    }
    var hasRegionReferenceMatch: Bool { regions.values.contains { $0.referenceCount > 0 } }
    var hasReferenceMatch: Bool { hasRegionReferenceMatch || skinMatch != nil }

    init() {}
    enum CodingKeys:String,CodingKey {
        case water,waterVar,dehazeAmt,autoDehaze,skyHue,autumn,blackWhite,contrast,exposure,saturation
        case temperature,tint,highlights,shadows,effectStrength,skinProtect,smooth,bright,faceLight,skinDeyellow,skinRosy,skinSpotFade,groupFaceBalance,portraitZones,portraitShape,matchStrength,enabled,regions
        case whiteBalanceVersion,colorDensity,highlightRollOff,lutId,lutStrength
        case shadowHue,shadowChroma,highlightHue,highlightChroma,midtoneHue,midtoneChroma,colorBalance,clarity,fade,hsl
        case whites,blacks,light,vibrance,texture,local,manualMasks
        case curves,sharpenAmount,sharpenRadius,sharpenDetail,sharpenMask,skinMatch
        case rotation,angle,flip,crop,rotationExpanded
    }
    init(from decoder:Decoder) throws {
        self.init()
        let c=try decoder.container(keyedBy:CodingKeys.self)
        water=try c.decodeIfPresent([Double].self,forKey:.water) ?? water
        enabled=try c.decodeIfPresent([String:Bool].self,forKey:.enabled) ?? enabled
        regions=try c.decodeIfPresent([String:RegionAdjustment].self,forKey:.regions) ?? regions
        skinProtect=try c.decodeIfPresent(Bool.self,forKey:.skinProtect) ?? true
        autoDehaze=try c.decodeIfPresent(Bool.self,forKey:.autoDehaze) ?? false
        waterVar=try c.decodeIfPresent(Double.self,forKey:.waterVar) ?? waterVar
        dehazeAmt=try c.decodeIfPresent(Double.self,forKey:.dehazeAmt) ?? dehazeAmt
        skyHue=try c.decodeIfPresent(Double.self,forKey:.skyHue) ?? skyHue
        autumn=try c.decodeIfPresent(Double.self,forKey:.autumn) ?? autumn
        blackWhite=try c.decodeIfPresent(Double.self,forKey:.blackWhite) ?? blackWhite
        contrast=try c.decodeIfPresent(Double.self,forKey:.contrast) ?? contrast
        exposure=try c.decodeIfPresent(Double.self,forKey:.exposure) ?? exposure
        saturation=try c.decodeIfPresent(Double.self,forKey:.saturation) ?? saturation
        temperature=try c.decodeIfPresent(Double.self,forKey:.temperature) ?? temperature
        tint=try c.decodeIfPresent(Double.self,forKey:.tint) ?? tint
        whiteBalanceVersion = try c.decodeIfPresent(Int.self, forKey: .whiteBalanceVersion) ?? 1
        colorDensity = try c.decodeIfPresent(Double.self, forKey: .colorDensity) ?? 0
        highlightRollOff = try c.decodeIfPresent(Double.self, forKey: .highlightRollOff) ?? 0
        lutId = try c.decodeIfPresent(String.self, forKey: .lutId) ?? ""
        lutStrength = try c.decodeIfPresent(Double.self, forKey: .lutStrength) ?? 1
        guard [1, 2].contains(whiteBalanceVersion), (0...1).contains(colorDensity),
              (0...1).contains(highlightRollOff), (0...1).contains(lutStrength),
              lutId.isEmpty || (lutId.utf8.count == 64 && lutId.allSatisfy({ "0123456789abcdef".contains($0) })) else {
            throw DecodingError.dataCorruptedError(forKey: .whiteBalanceVersion, in: c,
                                                   debugDescription: "调色参数或 LUT 编号无效")
        }
        highlights=try c.decodeIfPresent(Double.self,forKey:.highlights) ?? highlights
        shadows=try c.decodeIfPresent(Double.self,forKey:.shadows) ?? shadows
        effectStrength=try c.decodeIfPresent(Double.self,forKey:.effectStrength) ?? effectStrength
        shadowHue=try c.decodeIfPresent(Double.self,forKey:.shadowHue) ?? shadowHue
        shadowChroma=try c.decodeIfPresent(Double.self,forKey:.shadowChroma) ?? shadowChroma
        highlightHue=try c.decodeIfPresent(Double.self,forKey:.highlightHue) ?? highlightHue
        highlightChroma=try c.decodeIfPresent(Double.self,forKey:.highlightChroma) ?? highlightChroma
        midtoneHue=try c.decodeIfPresent(Double.self,forKey:.midtoneHue) ?? 0
        midtoneChroma=try c.decodeIfPresent(Double.self,forKey:.midtoneChroma) ?? 0
        colorBalance=try c.decodeIfPresent(Double.self,forKey:.colorBalance) ?? 0
        clarity=try c.decodeIfPresent(Double.self,forKey:.clarity) ?? 0
        curves=try c.decodeIfPresent([String:[[Double]]].self,forKey:.curves) ?? [:]
        sharpenAmount=try c.decodeIfPresent(Double.self,forKey:.sharpenAmount) ?? 0
        sharpenRadius=try c.decodeIfPresent(Double.self,forKey:.sharpenRadius) ?? 1
        sharpenDetail=try c.decodeIfPresent(Double.self,forKey:.sharpenDetail) ?? 0.25
        sharpenMask=try c.decodeIfPresent(Double.self,forKey:.sharpenMask) ?? 0
        fade=try c.decodeIfPresent(Double.self,forKey:.fade) ?? fade
        smooth=try c.decodeIfPresent(Double.self,forKey:.smooth) ?? smooth
        bright=try c.decodeIfPresent(Double.self,forKey:.bright) ?? bright
        faceLight=try c.decodeIfPresent(Double.self,forKey:.faceLight) ?? 0
        skinDeyellow=try c.decodeIfPresent(Double.self,forKey:.skinDeyellow) ?? 0
        skinRosy=try c.decodeIfPresent(Double.self,forKey:.skinRosy) ?? 0
        skinSpotFade=try c.decodeIfPresent(Double.self,forKey:.skinSpotFade) ?? 0
        groupFaceBalance=try c.decodeIfPresent(Double.self,forKey:.groupFaceBalance) ?? 0
        portraitZones=try c.decodeIfPresent([String:Double].self,forKey:.portraitZones) ?? [:]
        portraitShape=try c.decodeIfPresent([String:Double].self,forKey:.portraitShape) ?? [:]
        matchStrength=try c.decodeIfPresent(Double.self,forKey:.matchStrength) ?? matchStrength
        skinMatch=try c.decodeIfPresent(SkinReferenceAdjustment.self,forKey:.skinMatch)
        whites=try c.decodeIfPresent(Double.self,forKey:.whites) ?? 0
        blacks=try c.decodeIfPresent(Double.self,forKey:.blacks) ?? 0
        light=try c.decodeIfPresent(Double.self,forKey:.light) ?? 0
        vibrance=try c.decodeIfPresent(Double.self,forKey:.vibrance) ?? 0
        texture=try c.decodeIfPresent(Double.self,forKey:.texture) ?? 0
        hsl=try c.decodeIfPresent([String:[String:Double]].self,forKey:.hsl) ?? [:]
        local=try c.decodeIfPresent([String:LocalAdjustment].self,forKey:.local) ?? [:]
        manualMasks=try c.decodeIfPresent([String:RemovalOperation].self,forKey:.manualMasks) ?? [:]
        rotation=try c.decodeIfPresent(Double.self,forKey:.rotation) ?? 0
        angle=try c.decodeIfPresent(Double.self,forKey:.angle) ?? 0
        rotationExpanded=try c.decodeIfPresent(Bool.self,forKey:.rotationExpanded) ?? false
        flip=try c.decodeIfPresent(String.self,forKey:.flip) ?? ""
        crop=try c.decodeIfPresent([Double].self,forKey:.crop)
    }
}

struct ImportedPhoto: Decodable, Identifiable, Sendable, Equatable {
    var id: String
    var path: String
    var name: String
    var thumbnail: String
    var original: String
    var width: Int
    var height: Int
    var similarTo: String?
}

/// 多笔选区里的一笔：画笔、套索、点选物体或方框之一；subtract 表示从选区里减掉。
struct AIAnnotation: Codable, Equatable, Sendable {
    var kind: String
    var points: [[Double]]
    var color: String
    var text: String = ""
}

struct SelectionPart: Codable, Equatable, Sendable {
    var box: [Double]? = nil
    var strokes: [[[Double]]]? = nil
    var radius: Double? = nil
    var polygon: [[Double]]? = nil
    var point: [Double]? = nil
    var subtract = false
    /// 区分即梦标记工具和其他工具产生的点／框；旧数据可能没有此字段。
    var aiMarker: Bool? = nil
    /// 新建物体点选优先定位单个前景。
    var foregroundPoint: Bool? = nil

    /// 即梦的点标记和框标记才带编号；画笔、圈选属于选区。
    var isNumberedAIMarker: Bool { !subtract && aiMarker == true && (point != nil || box != nil) }

    /// 归一化外框：框选直接用它，点选给一个小方块，画笔／套索取轨迹外框。
    /// 标记块的缩略图按这个框裁。
    var bounds: [Double]? {
        if let box, box.count == 4, box[2] > box[0], box[3] > box[1] { return box }
        if let point, point.count == 2 {
            let side = 0.12
            return [max(0, point[0] - side / 2), max(0, point[1] - side / 2),
                    min(1, point[0] + side / 2), min(1, point[1] + side / 2)]
        }
        let points = strokes?.flatMap { $0 } ?? polygon ?? []
        guard let first = points.first, first.count == 2 else { return nil }
        var out = [first[0], first[1], first[0], first[1]]
        for p in points where p.count == 2 {
            out = [min(out[0], p[0]), min(out[1], p[1]), max(out[2], p[0]), max(out[3], p[1])]
        }
        return out[2] > out[0] && out[3] > out[1] ? out : nil
    }

    var kind: String {
        if strokes != nil { return "画笔" }
        if polygon != nil { return "套索" }
        if point != nil { return "点选物体" }
        return "方框"
    }

    /// 这一笔的中心（比例坐标），用来在画面上钉编号。
    var center: [Double] {
        if let point { return point }
        if let box { return [(box[0] + box[2]) / 2, (box[1] + box[3]) / 2] }
        var xs: [Double] = [], ys: [Double] = []
        for p in polygon ?? [] { xs.append(p[0]); ys.append(p[1]) }
        for stroke in strokes ?? [] { for p in stroke { xs.append(p[0]); ys.append(p[1]) } }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return [0.5, 0.5]
        }
        return [(minX + maxX) / 2, (minY + maxY) / 2]
    }
}

struct RemovalOperation: Codable, Equatable, Sendable {
    var box: [Double]
    var classes: [String]?
    var keep: [String]?
    /// 画笔轨迹（比例坐标折线）与笔刷半径（占画面宽度比例）
    var strokes: [[[Double]]]? = nil
    var radius: Double? = nil
    /// 套索多边形
    var polygon: [[Double]]? = nil
    /// 点选物体的位置
    var point: [Double]? = nil
    /// 换成 AI 生成图：存在 Application Support/SuiTone/generated 里的文件路径（此时 box 为整张）
    var generated: String? = nil
    /// 保存分层原件和变换；兼容旧工程，旧引擎仍能从 generated 打开本次合成。
    var layerRecipe: LayerRecipe? = nil
    /// 多笔选区（按顺序加减）；有它时忽略上面的单笔字段
    var parts: [SelectionPart]? = nil
    /// 新底图的裁切记录，或手动局部选区绘制时的构图。
    var geometry: GeometryAdjustment? = nil
    /// 进行移除修复时的取景，用于把屏幕上的选区映回未裁切底片。
    var repairView: GeometryAdjustment? = nil
}

struct GeometryAdjustment: Codable, Equatable, Sendable {
    var rotation = 0.0
    var angle = 0.0
    var rotationExpanded: Bool? = nil
    var flip = ""
    var crop: [Double]? = nil
}

struct EditSnapshot: Equatable {
    var assetID: String
    var parameters: AdjustmentParameters
    var operations: [RemovalOperation]
    var label: String
    var lookName: String
    var notes: [String]
    var quality = QualitySettings()
}

struct QualitySettings: Codable, Equatable, Sendable {
    var denoise = false
    var scale = 1
}

struct PhotoRecord: Identifiable {
    let imported: ImportedPhoto
    var id: String { imported.id }
    var assetID: String
    var parameters = AdjustmentParameters()
    var operations: [RemovalOperation] = []
    var starred = false
    var excluded = false
    var history: [EditSnapshot] = []
    var future: [EditSnapshot] = []
    var snapshots: [EditSnapshot] = []
    var previewPath: String?
    var lookName = "原图"
    var notes: [String] = []
    var ready = false
    var isMissing = false
    var quality = QualitySettings()

    /// 当前这一版是不是 AI 生成的（换过底片），界面要标出来，别让人以为是拍的。
    var aiGenerated: Bool { operations.contains { $0.generated != nil } }

    var snapshot: EditSnapshot {
        EditSnapshot(assetID: assetID, parameters: parameters, operations: operations, label: "调整",lookName:lookName,notes:notes,quality:quality)
    }
}

struct RegionInfo: Decodable, Sendable {
    var area: Double
    var confidence: Double
    var available: Bool
}

struct AnalysisResponse: Decodable, Sendable {
    var regions: [String: RegionInfo]
    var overlays: [String: String]
    var cacheHit: Bool
    var analysisMs: Double
    var inferenceCount: Int
}

struct PreviewResponse: Decodable, Sendable {
    var preview: String
    var renderMs: Double
    var cacheHit: Bool
    var inferenceCount: Int
    var dehazeAmt: Double
}

struct ImportResponse: Decodable, Sendable {
    var photos: [ImportedPhoto]
    var errors: [String]
}

struct MatchResponse: Decodable, Sendable {
    var params: AdjustmentParameters
    var learned: [String]
    var notes: [String]
    var boundary: String
}

struct RemoveResponse: Decodable, Sendable {
    var id: String
    var source: String
    var mask: String
}

struct ExportRename: Codable, Equatable, Sendable {
    var text = ""
    var start = 1
}

struct ExportWatermark: Codable, Equatable, Sendable {
    var text = ""
    var logo: String?
    var position = "bottom_right"
    var opacity = 0.6
    var size = 0.04
}

struct ExportOptions: Codable, Equatable, Sendable {
    var format: String? = "jpeg"
    var infoBar = false
    var place = ""
    var lut = false
    var denoise = false
    var scale = 1
    var quality = 94
    var psdDepth = 8
    var longEdge = 0
    var sharpen = "none"
    var onConflict = "rename"
    var rename: ExportRename?
    /// nil 时沿用老规矩：单张直接放，多张新建 SuiTone-时间。
    var subfolder: String?
    var watermark: ExportWatermark?
    var metadata = true
    /// JPEG 文件大小上限（KB）。先降品质，还超就缩小尺寸。
    var maxFileKb: Int?

    enum CodingKeys: String, CodingKey { case format, infoBar, place, lut, denoise, scale, quality, psdDepth, longEdge, sharpen, onConflict, rename, subfolder, watermark, metadata, maxFileKb }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(format, forKey: .format)
        try c.encode(infoBar, forKey: .infoBar)
        try c.encode(place, forKey: .place)
        try c.encode(lut, forKey: .lut)
        try c.encode(quality, forKey: .quality)
        try c.encode(psdDepth, forKey: .psdDepth)
        try c.encode(longEdge, forKey: .longEdge)
        try c.encode(sharpen, forKey: .sharpen)
        try c.encode(onConflict, forKey: .onConflict)
        try c.encodeIfPresent(rename, forKey: .rename)
        try c.encodeIfPresent(subfolder, forKey: .subfolder)
        try c.encodeIfPresent(watermark, forKey: .watermark)
        try c.encode(metadata, forKey: .metadata)
        try c.encodeIfPresent(maxFileKb, forKey: .maxFileKb)
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(String.self, forKey: .format)
        infoBar = try c.decodeIfPresent(Bool.self, forKey: .infoBar) ?? false
        place = try c.decodeIfPresent(String.self, forKey: .place) ?? ""
        lut = try c.decodeIfPresent(Bool.self, forKey: .lut) ?? false
        // 只读取旧调整记录；新记录把画质保存在每张照片上。
        denoise = try c.decodeIfPresent(Bool.self, forKey: .denoise) ?? false
        scale = try c.decodeIfPresent(Int.self, forKey: .scale) ?? 1
        quality = try c.decodeIfPresent(Int.self, forKey: .quality) ?? 94
        psdDepth = try c.decodeIfPresent(Int.self, forKey: .psdDepth) ?? 8
        longEdge = try c.decodeIfPresent(Int.self, forKey: .longEdge) ?? 0
        sharpen = try c.decodeIfPresent(String.self, forKey: .sharpen) ?? "none"
        onConflict = try c.decodeIfPresent(String.self, forKey: .onConflict) ?? "rename"
        rename = try c.decodeIfPresent(ExportRename.self, forKey: .rename)
        subfolder = try c.decodeIfPresent(String.self, forKey: .subfolder)
        watermark = try c.decodeIfPresent(ExportWatermark.self, forKey: .watermark)
        metadata = try c.decodeIfPresent(Bool.self, forKey: .metadata) ?? true
        maxFileKb = try c.decodeIfPresent(Int.self, forKey: .maxFileKb)
    }
}

/// 一组可以存起来、发给同事的导出设置。
struct ExportPreset: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var name: String
    var options: ExportOptions

    private static func builtin(_ id: String, _ name: String, _ change: (inout ExportOptions) -> Void) -> ExportPreset {
        var options = ExportOptions(); change(&options)
        return ExportPreset(id: id, name: name, options: options)
    }
    static let builtins = [
        builtin("full-jpeg", "全尺寸 JPEG") { _ in },
        builtin("compressed-jpeg", "压缩 JPEG") { $0.quality = 80; $0.longEdge = 2048; $0.sharpen = "screen" },
        builtin("png", "PNG") { $0.format = "png" },
        builtin("upload", "原文件名，直接放文件夹") { $0.subfolder = "" },
        builtin("psd", "PSD 分层") { $0.format = "psd" },
        builtin("raw-xmp", "RAW 加 XMP") { $0.format = "raw_xmp" },
    ]
    static let fileExtension = "suiexport"
}

struct ExportResponse: Decodable, Sendable {
    var directory: String
    var files: [String]
    var lutNote: String
    var failed: [ExportFailure]?
    var skipped: Int?
}

struct ExportFailure: Decodable, Sendable {
    var name: String
    var error: String
    var outputIndex: Int? = nil
}

struct ExportJob {
    let index: Int
    let photo: PhotoRecord
}

struct ExportIssue: Identifiable {
    let job: ExportJob
    let failure: ExportFailure
    var id: Int { job.index }
}

struct ExportFailureReport {
    let directory: String
    let options: ExportOptions
    let issues: [ExportIssue]
}

struct ProjectRecipe: Codable {
    var version: Int = 1
    var photos: [ProjectPhoto]
    var options: ExportOptions
}

struct ProjectPhoto: Codable {
    var path: String
    var params: AdjustmentParameters
    var operations: [RemovalOperation]
    var quality: QualitySettings? = nil

    func restoredQuality(options: ExportOptions) -> QualitySettings {
        quality ?? QualitySettings(denoise: options.denoise, scale: options.scale)
    }
}

enum RegionNames {
    static let all = ["water", "sky", "land", "person"]
    static func title(_ key: String) -> String {
        if key.hasPrefix("selection-") { return "选区" }
        return ["water": "水面", "sky": "天空", "land": "地面", "person": "人物", "skin": "肤色", "face-light": "人脸补光"][key] ?? key
    }
}
