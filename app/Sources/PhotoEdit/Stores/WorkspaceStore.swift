import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class WorkspaceStore {
    let engine: EngineClient
    init(engine: EngineClient = EngineClient()) { self.engine = engine }
    var photos: [PhotoRecord] = []
    var references: [ImportedPhoto] = []
    var referenceScopes: [String: String] = [:]
    var selectedIDs: Set<String> = []
    var currentID: String?
    var analysis: AnalysisResponse?
    var analysisError: String?
    var analysisAssetID: String?
    var analysisRequestID = UUID()
    /// 真的有一次「识别画面区域」在路上。界面上的转圈只看它，不看「有没有结果」，
    /// 否则只要有别处把 analysis 清空、又没人重新请求，转圈就永远停不下来。
    var analysisLoading = false
    /// 这张底图问过一次区域识别了。用来区分「还没问」和「问过没结果」——
    /// 前者该转圈等一下，后者该给「重新识别」，不能一直转。
    var analysisAttemptAssetID: String?
    /// 这次识别是什么时候发出的。同一张图在跑的不重复发，但超过 45 秒还没回来就允许重发，
    /// 免得一次没回来的请求把面板永久锁在转圈上。
    var analysisStartedAt: Date?
    /// 验收用：谁把 analysis 清掉的，按顺序记下来（换照片、换底图、撤销……）。
    var analysisClearedBy: [String] = []
    var targetedMixChannel: HSLMixChannel?
    var targetedMixHint = ""
    @ObservationIgnored var targetedMixDrag: TargetedMixDrag?
    @ObservationIgnored var targetedMixTask: Task<Void, Never>?
    var sharpDetailPoint: CGPoint?
    var sharpDetailSize: SharpDetailSize?
    var sharpDetailFrame: (input: SharpDetailInput, image: CGImage)?
    var sharpDetailLoading = false
    var sharpDetailFailed = false
    @ObservationIgnored var sharpDetailTask: Task<Void, Never>?
    var overlay = ""
    var manualOverlay: String?
    /// 局部区域的轮廓图（透明底，只画边缘），选中区域时常驻显示
    var localOutline: String?
    @ObservationIgnored var localPickTask: Task<Void, Never>?
    @ObservationIgnored var localOutlineTask: Task<Void, Never>?
    var overlayPreviewTask: Task<Void, Never>?
    var showOriginal = false
    /// 左右滑动对比：左侧原图、右侧调整后；splitPosition 为分隔线位置（0–1）。
    var splitCompare = false
    var splitPosition = 0.5
    var compareAvailable: Bool {
        current != nil && !grid && inspectorTab != "crop" && !repairEnabled && repairDraft == nil
            && !((floatingEditOpen || inspectorTab == "aiedit") && !selectionParts.isEmpty)
    }
    func toggleOriginal() {
        stopSharpDetail()
        stopTargetedMix()
        showOriginal.toggle()
        if showOriginal { splitCompare = false }
    }
    func toggleCompare() {
        guard compareAvailable else { return }
        stopSharpDetail()
        stopTargetedMix()
        if showOriginal || !overlay.isEmpty {
            showOriginal = false
            overlay = ""
            splitCompare = true
        } else {
            splitCompare.toggle()
        }
    }
    var grid = false
    var canvasZoom: CGFloat = 1.0
    var canvasPan: CGSize = .zero
    var requestedAdjustSubTab: String? = nil
    var preferredImageServiceInSettings: String? = nil
    var filmstripCollapsed = UserDefaults.standard.bool(forKey: "suitone.filmstripCollapsed") {
        didSet { UserDefaults.standard.set(filmstripCollapsed, forKey: "suitone.filmstripCollapsed") }
    }
    /// 画布衬底明暗：charcoal（#171717 Adobe 深炭黑）/ neutral（#212121）/ soft（#2C2C2C）
    var canvasBackdrop: String = UserDefaults.standard.string(forKey: "suitone.canvasBackdrop") ?? "charcoal" {
        didSet { UserDefaults.standard.set(canvasBackdrop, forKey: "suitone.canvasBackdrop") }
    }
    /// 双击照片缩放倍率（1.5 / 2.0 / 3.0）
    var doubleClickZoom: Double = {
        let v = UserDefaults.standard.double(forKey: "suitone.doubleClickZoom")
        return v >= 1.2 ? v : 2.0
    }() {
        didSet { UserDefaults.standard.set(doubleClickZoom, forKey: "suitone.doubleClickZoom") }
    }
    /// 预览清晰度（像素长边：1200 极速 / 1800 高清 / 2400 超清）
    var previewEdge: Int = {
        let v = UserDefaults.standard.integer(forKey: "suitone.previewEdge")
        return [1200, 1800, 2400].contains(v) ? v : 1800
    }() {
        didSet { UserDefaults.standard.set(previewEdge, forKey: "suitone.previewEdge") }
    }
    var showHistogram: Bool = UserDefaults.standard.object(forKey: "suitone.showHistogram") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showHistogram, forKey: "suitone.showHistogram") }
    }
    /// 右栏精确宽度（默认 336pt 舒适呼吸感，可自由拖拽 300~480pt）
    var inspectorWidth: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "suitone.inspectorWidth")
        return v >= 300 && v <= 480 ? CGFloat(v) : 336
    }() {
        didSet { UserDefaults.standard.set(Double(inspectorWidth), forKey: "suitone.inspectorWidth") }
    }
    var spacePanning = false
    var copiedLook: AdjustmentParameters?
    var copiedLookName: String?

    func copyAdjustments() {
        guard let photo = current else { return }
        copiedLook = photo.parameters
        copiedLookName = photo.lookName
        status = "已复制「\(photo.imported.name)」的调色参数（⇧⌘V 粘贴到其他照片）"
    }

    func pasteAdjustments() {
        guard let source = copiedLook, !targets.isEmpty, !controlsBlocked else { return }
        finishEditing()
        var before: [String: EditSnapshot] = [:]
        for target in targets { before[target.id] = target.snapshot }
        for target in targets {
            guard let i = photos.firstIndex(where: { $0.id == target.id }) else { continue }
            var merged = source
            // 粘贴调色时保留每张照片自己的裁切、旋转、翻转与手动选区。
            merged.crop = photos[i].parameters.crop
            merged.rotation = photos[i].parameters.rotation
            merged.angle = photos[i].parameters.angle
            merged.flip = photos[i].parameters.flip
            merged.manualMasks = photos[i].parameters.manualMasks
            photos[i].parameters = merged
            if let name = copiedLookName, !name.isEmpty { photos[i].lookName = name }
        }
        recordChange("粘贴调色", before: before)
        schedulePreview()
        status = targets.count > 1 ? "已将调色参数粘贴到 \(targets.count) 张照片" : "已粘贴调色参数"
    }

    func setCanvasZoom(_ factor: CGFloat) {
        guard factor.isFinite else { return }
        stopSharpDetail()
        let previous = max(1, canvasZoom)
        canvasZoom = min(4, max(1, factor))
        // 缩小时收回拖移量，避免照片落到画布外面。
        let relative = previous > 1 ? (canvasZoom - 1) / (previous - 1) : 0
        let ratio = min(relative, canvasZoom / previous)
        canvasPan = CGSize(width: canvasPan.width * ratio, height: canvasPan.height * ratio)
    }

    func zoomIn() {
        setCanvasZoom(canvasZoom < 1.05 ? 1.5 : canvasZoom * 1.35)
    }

    func zoomOut() {
        let next = canvasZoom / 1.35
        setCanvasZoom(next <= 1.06 ? 1 : next)
    }

    func zoomToDetail() {
        setCanvasZoom(2)
    }
    var canvasBackgroundColor: Color {
        switch canvasBackdrop {
        case "neutral": return Color(white: 0.12)
        case "soft": return Color(white: 0.165)
        default: return Color(white: 0.075)
        }
    }
    func resetCanvasZoom() { setCanvasZoom(1) }
    func cycleCanvasZoom() {
        setCanvasZoom(canvasZoom <= 1.05 ? CGFloat(doubleClickZoom) : 1)
    }
    var busy = false
    var importing = false
    var canReviewDuringImport = false
    var batchWorking = false
    var rendering = false
    var progressDone = 0
    var progressTotal = 0
    /// 右栏：chat / adjust 两页常驻；repair / quality 由画布工具栏进入，完成后回到 lastMainTab。
    var inspectorTab = "chat"
    var lastMainTab = "chat"
    var floatingEditOpen = false
    var floatingEditLayers = false
    var aiDraft = ""
    var selectedLayerID: UUID?
    var scopedLayerID: UUID?
    var layerTask: Task<Void, Never>?
    var layerError: String?
    var portraitEditingPhotoID: String?
    var toneControlFocus: ToneControlFocus?

    var canEditPortrait: Bool {
        guard let photo = current, photo.ready, targets.count == 1,
              analysisAttemptAssetID == photo.assetID, let analysis else { return false }
        return ["face-light", "face-spots", "face-balance"].contains { analysis.regions[$0]?.available == true }
    }

    func openPortraitControls() {
        guard let photo = current, canEditPortrait, !chatting, !toneControlsBlocked else { return }
        stopSharpDetail()
        finishEditing()
        selectLocalRegion(nil)
        portraitEditingPhotoID = photo.id
        inspectorTab = "adjust"
        grid = false
    }

    func portraitChange(for message: ChatMessage) -> Bool {
        guard !message.wasUndone, let id = currentID,
              let change = undoChanges.last(where: { $0.id == message.changeID }),
              let before = change.before[id], let after = change.after[id] else { return false }
        return before.parameters.faceLight != after.parameters.faceLight
            || before.parameters.skinDeyellow != after.parameters.skinDeyellow
            || before.parameters.skinSpotFade != after.parameters.skinSpotFade
            || before.parameters.groupFaceBalance != after.parameters.groupFaceBalance
    }

    func localChangeRegion(for message: ChatMessage) -> String? {
        guard !message.wasUndone, let photo = current,
              let change = undoChanges.last(where: { $0.id == message.changeID }),
              let before = change.before[photo.id], let after = change.after[photo.id] else { return nil }
        let left = before.parameters.local, right = after.parameters.local
        let regions = right.keys.filter { left[$0] != right[$0] && (RegionNames.all.contains($0)
            || photo.parameters.manualMasks[$0] != nil) }
        return regions.count == 1 ? regions.first : nil
    }

    func toneControls(for message: ChatMessage) -> [ToneControlDestination] {
        guard !message.wasUndone, let id = currentID,
              let change = undoChanges.last(where: { $0.id == message.changeID }),
              let before = change.before[id], let after = change.after[id] else { return [] }
        return ToneControlDestination.changed(from: before.parameters, to: after.parameters)
    }

    func openToneControl(_ destination: ToneControlDestination) {
        guard let photo = current, !chatting, !toneControlsBlocked else { return }
        stopSharpDetail()
        finishEditing()
        if targets.count != 1 { selectPhoto(photo.id, modifiers: []) }
        guard currentID == photo.id else { return }
        portraitEditingPhotoID = nil
        selectLocalRegion(nil)
        grid = false
        inspectorTab = "adjust"
        toneControlFocus = ToneControlFocus(photoID: photo.id, destination: destination)
    }

    func openAssistantLocalControls(_ region: String) {
        guard let photo = current, !chatting, !toneControlsBlocked else { return }
        stopSharpDetail()
        finishEditing()
        if targets.count != 1 { selectPhoto(photo.id, modifiers: []) }
        inspectorTab = "adjust"
        grid = false
        Task { @MainActor in
            await Task.yield()
            if currentID == photo.id, inspectorTab == "adjust" { selectLocalRegion(region) }
        }
    }
    /// 调整页「局部」里选中的区域（water / sky / land / person）。
    var localRegion: String?
    var myStyles: [MyStyle] = {
        guard let data = UserDefaults.standard.data(forKey: "myStyles") else { return [] }
        return (try? JSONDecoder().decode([MyStyle].self, from: data)) ?? []
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(myStyles), forKey: "myStyles") }
    }
    var styleFamily = "recommended"
    var styles: [StylePreset] = []
    var imageServices: [ImageService] = []
    var imageService = UserDefaults.standard.string(forKey: "imageService") ?? "" {
        didSet { UserDefaults.standard.set(imageService, forKey: "imageService") }
    }
    var imageModels: [String: String] = (UserDefaults.standard.dictionary(forKey: "imageModels") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(imageModels, forKey: "imageModels") }
    }
    /// 设置窗口：nil 关闭，"general" 通用，"chat" 对话和看图，"image" AI 改图，"models" 本地模型（所有入口都打开这一个窗口）
    var settingsTab: String?
    var localModels: LocalModelsStatus?
    var modelPollTask: Task<Void, Never>?
    /// 看图测试结果，键为「服务商|模型」；没测过的不在里面（界面写「看图未验证」）
    var visionChecks: [String: Bool] = (UserDefaults.standard.dictionary(forKey: "visionChecks") as? [String: Bool]) ?? [:] {
        didSet { UserDefaults.standard.set(visionChecks, forKey: "visionChecks") }
    }
    var generationTask: Task<Void, Never>?
    var topazTask: Task<Void, Never>?
    /// AI 改图面板最近一次生成对应的对话消息（面板显示它的进度和结果）
    var aiEditMessageID: UUID?
    /// 在画布上临时查看某个版本（不改照片，点「回到当前」或离开面板即恢复）
    var versionPreview: String?
    /// 验收截图用：启动参数 `-aiRefs` 带进来的参考图，进 AI 改图面板时自动填上
    var aiEditReferences: [String] = []
    /// 验收截图用：`-aiMention` 时自动在输入框里插一个图片块并弹出 @ 列表
    var aiMentionDemo = false
    /// 验收截图用：`-aiGenerate` 时自动用插入的图片块跑一次真实生成
    var aiAutoPrompt = false
    /// 出图服务是否已配好（密钥只在真正生成时才读钥匙串，这里看保存标记，避免弹授权框）
    var imageServiceReady: Bool {
        // 密钥的保存标记在 UserDefaults 里，不是可观察属性；改了密钥就动一下这个数，界面才会跟着刷新。
        _ = imageKeyRevision
        guard let service = imageServices.first(where: { $0.id == imageService }) else { return false }
        return service.id == "mock" || UserDefaults.standard.bool(forKey: "imageKeySaved." + service.id)
    }
    /// 密钥增删后自增，用来通知界面重新算 imageServiceReady
    var imageKeyRevision = 0

    /// 当前服务当前型号还能加几张参考图。数字来自引擎（照服务商官方文档），界面不自己定；
    /// 拿不到就当 0 张，宁可不加也不发出去被拒。
    var imageReferenceLimit: Int {
        guard let service = imageServices.first(where: { $0.id == imageService }) else { return 0 }
        let model = imageModels[service.id] ?? service.defaultModel
        return service.referenceLimits[model] ?? 0
    }

    /// 当前用的出图模型名（提示用）
    var imageModelName: String {
        guard let service = imageServices.first(where: { $0.id == imageService }) else { return "" }
        return imageModels[service.id] ?? service.defaultModel
    }
    var styleTiles: [String:String] = [:]
    var styleTileTask: Task<Void,Never>?
    var styleFillTask: Task<Void,Never>?
    /// 按照片内容排的风格顺序；只影响首屏顺序和推荐标记，不删任何风格。
    var styleGuide: StyleGuide?
    var styleGuideAssetID: String?
    var status = "正在检查本地引擎…"
    var error: String?
    var matchNotes: [String] = []
    var matchOnly = "all"
    var previewMilliseconds: Double?
    var selectionBox: [Double]?
    /// 修复选法：brush 画笔 / lasso 套索 / object 点选物体 / box 方框
    var repairTool = "brush"
    /// 从 AI 改图进入选区时，使用当前模型对应的选法。
    var selectionForAI = false
    var aiAnnotations: [AIAnnotation] = []
    var annotationEditBefore: [AIAnnotation]?
    /// 选中了哪一条批注（文字 / 箭头 / 涂画）：选中才能拖、改颜色或按 Delete 单独删除。
    var activeAnnotationIndex: Int?
    /// 选中了画布上哪一个编号标记（selectionParts 里的索引）：选中可拖动位置或直接 Delete 删除。
    var selectedMarkIndex: Int?
    /// 正在输入的是哪一条；nil 表示不在输入状态（选中还在）。
    var editingAnnotationIndex: Int?
    var annotationDraft: [[Double]] = []
    var annotationColor = "yellow"
    /// 从选区返回 AI 改图后是否要把光标放进输入框（一次性）。
    var focusAIEditor = false
    var aiSelectionGuidance: String {
        selectionParts.contains { $0.strokes != nil || $0.polygon != nil || $0.subtract } ? "marked" : "coordinates"
    }
    var supportsJimengSelection: Bool {
        let model = imageModelName.lowercased()
        return imageService == "jimeng" && (model.hasPrefix("doubao-seedream-5-5") || model.hasPrefix("doubao-seedream-5-0-pro") || model.hasPrefix("doubao-seedream-5-0-flash"))
    }

    var canUndoMarkup: Bool {
        guard !undoBlocked else { return false }
        if let last = undoChanges.last,
           (last.selectionBefore != nil || last.annotationsBefore != nil),
           (last.selectionPhotoID == nil || last.selectionPhotoID == currentID) {
            return true
        }
        return !selectionParts.isEmpty || !aiAnnotations.isEmpty
    }

    var canRedoMarkup: Bool {
        guard !redoBlocked, let next = redoChanges.last else { return false }
        return (next.selectionAfter != nil || next.annotationsAfter != nil)
            && (next.selectionPhotoID == nil || next.selectionPhotoID == currentID)
    }

    func undoMarkup() {
        finishAnnotationText()
        if let last = undoChanges.last,
           (last.selectionBefore != nil || last.annotationsBefore != nil),
           (last.selectionPhotoID == nil || last.selectionPhotoID == currentID) {
            undo()
            return
        }
        if !selectionParts.isEmpty {
            undoSelectionPart()
        } else if !aiAnnotations.isEmpty {
            let before = aiAnnotations
            aiAnnotations.removeLast()
            activeAnnotationIndex = nil
            recordAnnotationChange("删除上一笔批注", before: before)
        }
    }

    func redoMarkup() {
        finishAnnotationText()
        guard canRedoMarkup else { return }
        redo()
    }
    /// 以前只认 `repairEnabled`，从选区返回 AI 改图后标记就「看得见、动不了」——
    /// 写完字还想拖一下、或者就在这一页补一笔，都得能行。
    var annotationEditingEnabled: Bool {
        guard selectionForAI, supportsJimengSelection else { return false }
        return repairEnabled || inspectorTab == "aiedit"
    }

    func openAISelection() {
        selectionForAI = true
        // 即梦模式默认「标记」；已有标记时保留上次用的画笔／圈选，别把人打断。
        if supportsJimengSelection, (selectionParts.isEmpty && aiAnnotations.isEmpty) || !["mark", "brush", "lasso", "ink", "arrow", "text"].contains(repairTool) {
            repairTool = "mark"
        }
        if !supportsJimengSelection && !["brush", "lasso", "object", "box"].contains(repairTool) { repairTool = "brush" }
        if floatingEditOpen || inspectorTab == "aiedit" { repairEnabled = true; splitCompare = false }
        else { inspectorTab = "selection" }
    }

    /// 标完位置回 AI 改图，并把光标放进输入框——以前要自己找回来，还点不到输入。
    func finishAISelection() {
        guard selectionForAI else { return }
        // 回 AI 改图页之前先把没写完的文字收尾：空框不留，写好的保持选中。
        finishAnnotationText()
        if floatingEditOpen { endFloatingSelection() }
        else { inspectorTab = "aiedit" }
        focusAIEditor = true
    }
    var repairStrokes: [[[Double]]] = []
    var repairPolygon: [[Double]] = []
    var repairPoint: [Double]?
    var brushSize = 0.025
    /// 多笔选区：已画好的各笔（选区、移除、AI 改图三页共用）
    var selectionParts: [SelectionPart] = []
    /// 工具条上选的是「减去」；按住 ⌥ 也临时算减去
    var selectionSubtract = false
    /// 方框选法拖动中的框（松手才变成一笔）
    var selectionDraftBox: [Double]?
    /// 引擎合成后的选区样子（透明底，选中部分半透明填充＋白边）
    var selectionOverlay: String?
    /// 当前 overlay 的标注色：red 普通选区 / cyan AI 改图页的选区（画面重点，颜色区分）
    var selectionOverlayColor = "red"
    /// 正在继续编辑的已保存选区（局部调整里的手动选区）
    var editingSelectionKey: String?
    var selectionRevision = 0
    var repairMode = "box"
    var repairClasses = "railing, fence"
    var repairEnabled = false
    var repairMaskOverlay: String?
    var cutoutPreview: String?
    var cutoutSnapshot: EditSnapshot?
    /// 本机人像细节与塑形按需查看的面部作用区轮廓叠加图（拖动任意滑块时自动隐去）。
    var portraitStudioOverlayPath: String?
    var portraitStudioError: String?
    private var portraitStudioWarmedKey: String?
    var repairDraft: RepairDraft?
    var repairShowingBefore = false
    var repairRevision = 0
    var exportOptions = ExportOptions()
    var showExportOptions = false
    var showExportFailures = false
    var showSyncOptions = false
    var showWebImport = false
    var showCull = false
    var showShortcuts = false
    var showingResetConfirm = false
    var pendingRemoval: PendingRemovalConfirmation?
    var cullMetrics: [String: CullMetrics] = [:]
    var cullGroups: [String: Int] = [:]
    var cullProgress = 0
    var cullAnalysisRunning = false
    var cullBackgroundAlbumID: String?
    var cullFailed: Set<String> = []
    var showAutoImport = false
    var showPhotoLive = false
    var showPhotoLiveReview = false
    var photoLiveState = PhotoLiveState()
    var photoLiveSettings = PhotoLiveSettings.loadSaved()
    var photoLivePending = false
    var photoLiveWarning: String?
    @ObservationIgnored var photoLiveMonitor: Task<Void, Never>?
    /// 用户的个人审美偏好（1–2 句话），对话调色时自动带给 AI
    var tastePreference: String = UserDefaults.standard.string(forKey: "tastePreference") ?? "" {
        didSet { UserDefaults.standard.set(tastePreference, forKey: "tastePreference") }
    }
    var importStyle = WorkspaceStore.savedImportStyle()
    var autoImport = WorkspaceStore.savedAutoImport()
    var autoImportTask: Task<Void, Never>?
    var autoImportWaiting: [String: Int] = [:]
    var autoImportCount = 0
    var webImportQueue: Task<Void, Never>?
    var webImportController: WebImportController?
    var exportFolder = WorkspaceStore.savedExportFolder()
    var exportPresets = WorkspaceStore.savedExportPresets()
    var selectedExportPreset = ExportPreset.builtins[0].id
    var photoFilter = PhotoFilter.all
    var syncGroups = WorkspaceStore.savedSyncGroups()
    var copiedSettings: CopiedSettings?
    var lastExport: String?
    var exportFailureReport: ExportFailureReport?
    var undoChanges: [WorkspaceChange] = []
    var redoChanges: [WorkspaceChange] = []
    /// 历史面板里高亮「当前停在哪一步」；nil 表示还在原始导入状态（没做过任何改动）。
    var activeStepID: String? = nil
    /// 图集（导入批次）记录：关掉应用再打开还在，跟 Lightroom 的目录一样。
    var albums: [LibraryAlbum] = []
    var currentAlbumID: String?
    var albumSteps: [LibraryStep] = []
    /// 图集栏默认收起：首页是门面，全宽更干净；打开过一次就记住用户的选择。
    var showLibrary = UserDefaults.standard.object(forKey: "showLibrary") as? Bool ?? false {
        didSet { UserDefaults.standard.set(showLibrary, forKey: "showLibrary") }
    }
    var libraryTask: Task<Void, Never>?
    /// 只在单元测试里设置：把图集写到指定目录，几个测试并行时不互相踩。
    /// 验收时传 `-libraryDirectory 路径`，测试窗口不写用户真实的图集。
    var libraryDirectory: URL? = UserDefaults.standard.string(forKey: "libraryDirectory").map { URL(fileURLWithPath: $0) }
    /// 拖动自由旋转时的临时角度（度）：画面先在本地实时跟着转，松手才让引擎精确渲染
    var angleDraft: Double?
    var rotationEditing = false
    /// 裁切页正在框的范围（0–1 比例）；裁切比例选的是哪一档
    var cropExpanded = false
    var cropBaseline: [Double]?
    var rotationFrameAnchor: [Double]?
    var rotationFrameAnchorAngle = 0.0
    var cropDraft: [Double]?
    /// 是否正在框选：确定、按回车、离开裁切页或换照片之后都算「裁完」，框收起来。
    /// 框一直压在画面上，看起来像「点了确定没生效」。
    var cropEditing = false
    var cropAspect = "original"
    /// 裁切框没应用就要换照片时，先挂起目标，弹一句「应用还是不应用」
    var pendingCropSwitchTarget: String?
    var cropSwitchPrompt = false
    var providers: [AssistantProvider] = []
    var assistantProvider = UserDefaults.standard.string(forKey: "assistantProvider") ?? "codex" {
        didSet { UserDefaults.standard.set(assistantProvider, forKey: "assistantProvider") }
    }
    /// 已从钥匙串读出的密钥，按服务商缓存；只在选中该服务商时读取，避免反复弹钥匙串授权。
    var apiKeys: [String: String] = [:]
    var apiModels: [String: String] = (UserDefaults.standard.dictionary(forKey: "apiModels") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(apiModels, forKey: "apiModels") }
    }
    var customBaseURL: String = UserDefaults.standard.string(forKey: "customBaseURL") ?? "" {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: "customBaseURL") }
    }
    /// 对话调整必须看图；用户对每个服务商同意一次后记住。
    var visionConsents: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "visionConsents") ?? []) {
        didSet { UserDefaults.standard.set(Array(visionConsents).sorted(), forKey: "visionConsents") }
    }
    var extendedVisionReviews: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "extendedVisionReviews") ?? []) {
        didSet { UserDefaults.standard.set(Array(extendedVisionReviews).sorted(), forKey: "extendedVisionReviews") }
    }
    var visionEnabled: Bool { visionConsents.contains(assistantProvider) }
    var extendedVisionReviewEnabled: Bool { visionEnabled && extendedVisionReviews.contains(assistantProvider) }
    var currentProvider: AssistantProvider? { providers.first { $0.id == assistantProvider } }
    var usesAPI: Bool { currentProvider?.isAPI ?? false }

    func loadAPIKey() {
        guard usesAPI, apiKeys[assistantProvider] == nil else { return }
        let key = Keychain.read(assistantProvider) ?? ""
        apiKeys[assistantProvider] = key
        if !key.isEmpty { UserDefaults.standard.set(true, forKey: "apiKeySaved." + assistantProvider) }

    }

    /// 哪些 API 服务存过密钥（只看标记，不读钥匙串，避免为显示状态弹授权框）
    func apiKeySaved(_ provider: String) -> Bool {
        UserDefaults.standard.bool(forKey: "apiKeySaved." + provider) || !(apiKeys[provider] ?? "").isEmpty
    }

    func saveAPISettings(provider: String, key: String?, model: String, baseURL: String) {
        if let key {
            Keychain.save(key, for: provider); apiKeys[provider] = key
            UserDefaults.standard.set(!key.isEmpty, forKey: "apiKeySaved." + provider)
        }
        apiModels[provider] = model
        if provider == "custom" { customBaseURL = baseURL }
    }

    /// 当前服务商需要的接入参数；本机账号返回 nil。API 缺密钥、模型或地址时视为未配置。
    var apiCredentials: APICredentials? {
        guard let provider = currentProvider, provider.isAPI else { return nil }
        let model = apiModels[provider.id] ?? provider.models.first ?? ""
        return APICredentials(key: apiKeys[provider.id] ?? "", model: model, baseURL: provider.needsBaseUrl ? customBaseURL : "")
    }

    var assistantReady: Bool {
        guard let provider = currentProvider, provider.available else { return false }
        guard provider.isAPI else { return true }
        guard let credentials = apiCredentials, !credentials.key.isEmpty, !credentials.model.isEmpty else { return false }
        return !provider.needsBaseUrl || !credentials.baseURL.isEmpty
    }
    var suggestions: [SuggestionCard] = []
    var suggestionSource = "local"
    var aiSuggestionCache: [String: [SuggestionCard]] = [:]
    var chatDraft = ""
    var chatMessages: [ChatMessage] = []
    var assistantHistoryStart = 0
    var chatting = false
    var assistantJobID: String?
    var assistantCancellationRequested = false
    var assistantApplying = false
    var assistantPhase = ""
    var importTask: Task<Void, Never>?
    var batchTask: Task<Void, Never>?
    var assistantTask: Task<Void, Never>?
    @ObservationIgnored var batchToneOverviewTask: Task<Void, Never>?
    var editingOrigin: EditSnapshot?
    var editingPhoto: String?
    var previewVersion = 0
    var previewTask: Task<Void, Never>?
    var analysisTask: Task<Void, Never>?

    var currentIndex: Int? { photos.firstIndex { $0.id == currentID } }
    var current: PhotoRecord? { currentIndex.map { photos[$0] } }
    var selected: [PhotoRecord] { photos.filter { selectedIDs.contains($0.id) && !$0.excluded } }
    var included: [PhotoRecord] { photos.filter { !$0.excluded } }
    /// 默认只改当前照片；在选片条里多选（含当前照片）后，改动作用于所选。
    var targets: [PhotoRecord] {
        guard let current, !current.excluded, !current.isMissing else { return [] }
        let chosen = selected.filter { !$0.isMissing }
        return chosen.count > 1 && selectedIDs.contains(current.id) ? chosen : [current]
    }
    var scopeLabel: String { targets.count > 1 ? "所选 \(targets.count) 张" : "当前照片" }
    var canUndo: Bool { !undoChanges.isEmpty }
    var canRedo: Bool { !redoChanges.isEmpty }
    var controlsBlocked: Bool { layerTask != nil || busy || importing || batchWorking || repairDraft != nil }
    var toneControlsBlocked: Bool {
        layerTask != nil || busy || batchWorking || repairDraft != nil || (importing && (!canReviewDuringImport || current?.ready != true || targets.count != 1))
    }
    var undoBlocked: Bool { toneControlsBlocked || (importing && undoChanges.last?.libraryBefore != nil) }
    var redoBlocked: Bool { toneControlsBlocked || (importing && redoChanges.last?.libraryAfter != nil) }
    var batchProgress: Bool { importing || batchWorking }

    func start() async {
        do {
            let missing = try await engine.health()
            if missing.isEmpty { status = "就绪" }
            else { status = "就绪（部分本地模型待按需下载）" }
            struct Providers: Decodable { var providers: [AssistantProvider] }
            struct Services: Decodable { var services: [ImageService] }
            struct Styles: Decodable { var styles: [StylePreset] }
            let showMock = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mockImageService"] != nil
            async let modelsTask: Void = refreshModels()
            async let providersReq: Providers = engine.get("assistant-providers")
            async let servicesReq: Services? = try? engine.get("image-services")
            async let stylesReq: Styles = engine.get("styles")
            let (response, servicesResp, stylesResp, _) = try await (providersReq, servicesReq, stylesReq, modelsTask)
            providers = response.providers
            imageServices = (servicesResp?.services ?? []).filter { $0.id != "mock" || showMock }
            styles = stylesResp.styles
            if !providers.contains(where: { $0.id == assistantProvider && $0.available }),
               let first = providers.first(where: \.available) { assistantProvider = first.id }
            loadAPIKey()
            applyLaunchOptions()
            // 上次关掉时正在弄的那批照片，重新打开就接着弄；图集列表也一并读回来。
            // 用命令行指定了要导入的图时（验收截图）不自动打开，免得把刚导入的顶掉。
            loadLibrary()
            if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["importOnLaunch"] == nil,
               UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["debugWelcome"] == nil,
               let recent = albums.first { openAlbum(recent) }
        } catch { self.error = error.localizedDescription; status = "引擎未就绪" }
    }

    /// 验收截图用：`open SuiTone.app --args -importOnLaunch "a.jpg|b.jpg" -openTab adjust -selectCount 2 -localRegion sky`。
    /// 参数只来自本次启动命令行（NSArgumentDomain），不写入偏好设置。
    func applyLaunchOptions() {
        let options = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        // 验收截图用：不展开图集栏。`-hideLibrary 1`
        if options["hideLibrary"] != nil { showLibrary = false }
        // 验收截图用：停在首页。`-debugWelcome 1 -windowSize 1180x780`
        if options["debugWelcome"] != nil {
            // 窗口尺寸要设两次：SwiftUI 建窗时还会按自己的默认尺寸铺一次，晚一步再设才落得住。
            func sizeWindow() {
                guard let size = (options["windowSize"] as? String)?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
                      let window = NSApp.windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
                else { return }
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: size[0], height: size[1] + 28)), display: true)
            }
            sizeWindow()
            // 铺窗和恢复窗口状态都在前两秒里，多按几次才稳。
            Task {
                for delay in [600, 1600, 3000] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    sizeWindow()
                }
            }
            return
        }
        guard let paths = options["importOnLaunch"] as? String else { return }
        importURLs(paths.split(separator: "|").map { URL(fileURLWithPath: String($0)) })
        Task {
            for _ in 0..<120 where !(photos.count >= 1 && photos.allSatisfy(\.ready) && !importing) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            grid = false
            if let size = (options["windowSize"] as? String)?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
               let window = NSApp.windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: size[0], height: size[1] + 28)), display: true)
            }
            if let count = Int(options["selectCount"] as? String ?? ""), count > 1 {
                selectedIDs = Set(photos.prefix(count).map(\.id)); activate(photos.first?.id)
            }
            // 验收 AI 改图面板用：直接带上参考图，省得每次手点。`-aiRefs "a.jpg|b.jpg"`
            if let refs = options["aiRefs"] as? String {
                aiEditReferences = refs.split(separator: "|").map(String.init).filter { !$0.isEmpty }
            }
            // 验收用：加一张参考图并真的跑一次匹配，复现「匹配完局部调整一直在转」。`-matchRefs "ref.jpg"`
            if let refs = options["matchRefs"] as? String {
                Task {
                    for path in refs.split(separator: "|") {
                        importURLs([URL(fileURLWithPath: String(path))], reference: true)
                    }
                    try? await Task.sleep(for: .milliseconds(2500))
                    print("debugMatch 匹配前 分析=\(analysis == nil ? "nil" : "有") 正在识别=\(analysisLoading) 清空记录=\(analysisClearedBy)")
                    match()
                    try? await Task.sleep(for: .seconds(6))
                    print("debugMatch 匹配后 分析=\(analysis == nil ? "nil" : "有") 正在识别=\(analysisLoading) "
                          + "错误=\(analysisError ?? "-") 清空记录=\(analysisClearedBy) 页=\(inspectorTab)")
                    fflush(stdout)
                }
            }
            // 这几个开关要赶在切页面前设好：面板是切页那一瞬间 onAppear 的，
            // 晚一步设就等于没设（以前 -aiMention 一直是这个毛病）。
            // 标记要更早：面板 onAppear 会按「有没有标记」决定 onlySelection，
            // 标记来晚了它就把 onlySelection 翻成假，顺带把 selectionForAI 清掉。
            if let spec = options["selectionMarks"] as? String {
                for item in spec.split(separator: "|") {
                    let text = String(item)
                    let numbers = text.split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) }
                    if text.hasPrefix("b:"), numbers.count >= 4 {
                        selectionParts.append(SelectionPart(box: Array(numbers.prefix(4)), aiMarker: true))
                    } else if numbers.count >= 2 {
                        selectionParts.append(SelectionPart(point: Array(numbers.prefix(2)), aiMarker: true))
                    }
                }
                refreshSelection()
            }
            if options["aiMention"] != nil { aiMentionDemo = true }
            if options["aiGenerate"] != nil { aiAutoPrompt = true }
            for index in ((options["markPicked"] as? String) ?? "").split(separator: ",").compactMap({ Int($0) }) where photos.indices.contains(index) { photos[index].starred = true }
            for index in ((options["markExcluded"] as? String) ?? "").split(separator: ",").compactMap({ Int($0) }) where photos.indices.contains(index) { photos[index].excluded = true }
            if options["gridOnLaunch"] != nil { grid = true }
            if options["openSheet"] as? String == "sync" { showSyncOptions = true }
            if options["openSheet"] as? String == "webimport" { showWebImport = true }
            if options["openSheet"] as? String == "cull" { showCull = true }
            if options["openSheet"] as? String == "shortcuts" { showShortcuts = true }
            if options["openSheet"] as? String == "autoimport" { showAutoImport = true }
            if options["openSheet"] as? String == "export" { showExportOptions = true }
            if let tab = options["openTab"] as? String { inspectorTab = tab }
            if let subTab = options["openSubTab"] as? String { requestedAdjustSubTab = subTab }
            // 验收截图用：直接进「从 AI 改图画选区」的状态。`-aiSelection 1`
            if options["aiSelection"] != nil { selectionForAI = true }
            // 验收截图用：套一款风格再截。`-applyStyle nightfilm`
            if let styleID = options["applyStyle"] as? String, styles.contains { $0.id == styleID } {
                try? await Task.sleep(for: .milliseconds(600))
                if let preset = styles.first(where: { $0.id == styleID }) {
                    styleFamily = preset.creative ? "creative" : "natural"
                }
                applyStyle(styleID)
            }
            // 验收截图用：右栏风格区先停在哪个分组。`-styleFamily creative`
            if let family = options["styleFamily"] as? String, ["natural", "creative", "mine"].contains(family) {
                styleFamily = family
            }
            // 验收用：假装这家服务已经存过密钥，检查「删除密钥」按钮和主界面的模型显示。`-debugImageKey jimeng`
            // 只补缺：不覆盖用户已保存的密钥标记、服务选择和模型——以前每次验收启动都把模型拍回默认，用户选的 flash 老是变回 pro。
            if let id = options["debugImageKey"] as? String {
                if !UserDefaults.standard.bool(forKey: "imageKeySaved." + id) {
                    UserDefaults.standard.set(true, forKey: "imageKeySaved." + id)
                    imageKeyRevision &+= 1
                }
                if imageService.isEmpty { imageService = id }
                if imageModels[id] == nil { imageModels[id] = imageServices.first(where: { $0.id == id })?.defaultModel ?? "" }
            }
            if let settings = options["openSettings"] as? String { settingsTab = settings }
            if let point = (options["selectionPoint"] as? String)?.split(separator: ",").compactMap({ Double($0) }), point.count == 2 {
                try? await Task.sleep(for: .milliseconds(500))
                repairTool = "object"; repairPoint = point; commitSelectionPart()
            }
            // 验收截图用：一次摆好几处标记，检查编号和画布角标。
            // `-selectionMarks "p:0.32,0.55|b:0.55,0.3,0.78,0.6"`（p=点一下，b=框一块）
            // （解析提前到切页之前了，这里只留原注释位置说明。）
            // 验收截图用：直接给裁切页一个框。`-cropBox "0.15,0.1,0.6,0.7"`
            if let box = (options["cropBox"] as? String)?.split(separator: ",").compactMap({ Double($0) }), box.count == 4 {
                try? await Task.sleep(for: .milliseconds(800))
                inspectorTab = "crop"
                cropDraft = box
            }
            // 验收用：进页时就用某个工具、带上一条文字批注，省得每次手点。
            // `-repairTool text -annotationText "0.3,0.35:把这块换成晚霞"`
            if let tool = options["repairTool"] as? String { repairTool = tool }
            if let spec = (options["annotationText"] as? String)?.split(separator: ":", maxSplits: 1) {
                let numbers = spec[0].split(separator: ",").compactMap { Double($0) }
                if numbers.count == 2 {
                    try? await Task.sleep(for: .milliseconds(600))
                    aiAnnotations.append(AIAnnotation(kind: "text", points: [Array(numbers.prefix(2))],
                                                      color: annotationColor,
                                                      text: spec.count > 1 ? String(spec[1]) : ""))
                    activeAnnotationIndex = aiAnnotations.count - 1
                }
            }
            // 验收用：往窗口里注入一次真实拖动，验证裁切框真的能拖。`-debugDrag "0.28,0.30,0.55,0.70"`
            if let spec = options["debugDrag"] as? String {
                try? await Task.sleep(for: .milliseconds(1200))
                await DebugDrag.run(spec, box: { [weak self] in self?.cropDraft },
                                    tab: { [weak self] in
                                        guard let self else { return "?" }
                                        return "\(inspectorTab) 已写入=\(String(describing: current?.parameters.crop))"
                                    })
            }
            // 验收用：真点一下画面（可指定连击），验「单击只选中、双击才新建」。`-debugClick "0.42,0.55@2"`
            if let spec = options["debugClick"] as? String {
                try? await Task.sleep(for: .milliseconds(1400))
                await DebugClick.run(spec) { [weak self] in
                    guard let self else { return "?" }
                    return "批注=\(aiAnnotations.map { "\($0.kind):\($0.text)" }) 选中=\(String(describing: activeAnnotationIndex)) 输入=\(String(describing: editingAnnotationIndex)) 工具=\(repairTool) 可编辑=\(annotationEditingEnabled) 选区模式=\(selectionForAI) 即梦=\(supportsJimengSelection) 服务=\(imageService) 模型=\(imageModelName)"
                }
            }
            // 验收用：往输入框里真打一串字（\n 当回车），复现「写完回车 → 再点空白」的流程。`-debugType "测试\n"`
            if let text = options["debugType"] as? String {
                try? await Task.sleep(for: .milliseconds(600))
                await DebugType.run(text) { [weak self] in
                    guard let self else { return "?" }
                    return "批注=\(aiAnnotations.map { "\($0.kind):\($0.text)" }) 选中=\(String(describing: activeAnnotationIndex)) 输入=\(String(describing: editingAnnotationIndex))"
                }
            }
            // 验收用：打字回车之后再点一次（同一个参数域里 -debugClick 只能出现一次，这里补第二段）。
            if let spec = options["debugClick2"] as? String {
                try? await Task.sleep(for: .milliseconds(600))
                await DebugClick.run(spec) { [weak self] in
                    guard let self else { return "?" }
                    return "批注=\(aiAnnotations.map { "\($0.kind):\($0.text)" }) 选中=\(String(describing: activeAnnotationIndex)) 输入=\(String(describing: editingAnnotationIndex))"
                }
            }
            // 验收用：真按一次回车，确认它等于点「确定」。`-debugKey return`
            if let key = options["debugKey"] as? String, key == "return" {
                try? await Task.sleep(for: .milliseconds(1200))
                await DebugKey.pressReturn(box: { [weak self] in self?.cropDraft },
                                           applied: { [weak self] in self?.current?.parameters.crop },
                                           tab: { [weak self] in self?.inspectorTab ?? "?" })
            } else if let key = options["debugKey"] as? String {
                // 验收用：方向键换照片、⌫ 删一笔、Esc 退出。`-debugKey right`
                try? await Task.sleep(for: .milliseconds(1500))
                await DebugKey.press(key) { [weak self] in
                    guard let self else { return "?" }
                    return "页=\(inspectorTab) 当前=\(currentID ?? "-") 选区笔数=\(selectionParts.count)"
                }
            }
            // 验收用：模拟切到下一张，看「裁切是否应用」有没有拦住。`-debugSwitchPhoto apply|discard|cancel|ask`
            if let mode = options["debugSwitchPhoto"] as? String, photos.count > 1 {
                try? await Task.sleep(for: .milliseconds(1500))
                activate(photos[1].id)
                print("debugSwitchPhoto 切换请求后 当前=\(currentID ?? "-") 弹窗=\(cropSwitchPrompt) "
                      + "目标=\(pendingCropSwitchTarget ?? "-")")
                fflush(stdout)
                if mode != "ask" {
                    try? await Task.sleep(for: .milliseconds(800))
                    if mode == "return" {
                        // 卡片挂着时按回车，应当等于「应用并切换」。
                        await DebugKey.pressReturn(box: { [weak self] in self?.cropDraft },
                                                   applied: { [weak self] in self?.current?.parameters.crop },
                                                   tab: { [weak self] in self?.inspectorTab ?? "?" })
                    } else if mode == "cancel" {
                        cancelCropSwitch()
                    } else {
                        confirmCropSwitch(apply: mode == "apply")
                    }
                    print("debugSwitchPhoto \(mode) 后 当前=\(currentID ?? "-") "
                          + "第一张裁切=\(String(describing: photos[0].parameters.crop)) 框=\(String(describing: cropDraft)) "
                          + "弹窗=\(cropSwitchPrompt)")
                    fflush(stdout)
                }
            }
            // 验收用：跑一次「确定」，看会不会跳页。`-debugAction finishCrop`
            if let action = options["debugAction"] as? String {
                try? await Task.sleep(for: .milliseconds(600))
                if action == "finishCrop" {
                    let before = inspectorTab
                    finishCrop()
                    print("debugAction 点确定前=\(before) 后=\(inspectorTab) 已写入=\(String(describing: current?.parameters.crop)) "
                          + "历史条数=\(undoChanges.count)")
                    fflush(stdout)
                } else if action == "finishAISelection" {
                    // 验收用：点「完成」，确认回到 AI 改图并把光标交给输入框。
                    finishAISelection()
                    print("debugAction 完成后 页=\(inspectorTab) 聚焦=\(focusAIEditor) 标记=\(selectionParts.count)")
                    fflush(stdout)
                }
            }
            if let region = options["localRegion"] as? String {
                loadAnalysis(); try? await Task.sleep(for: .seconds(2)); selectLocalRegion(region)
            }
            // 验收用：让输入框里第一张图片块弹出小预览，截图核对它长什么样。
            if options["debugMentionPreview"] != nil {
                try? await Task.sleep(for: .milliseconds(2500))
                NotificationCenter.default.post(name: .debugMentionPreview, object: nil)
            }
        }
    }

    func activate(_ id: String?) {
        // 裁切框还有没应用的改动就要换照片：先问一句「这张的裁切应用不应用」。
        // 不问的话，上一张的框会留在下一张上，再点「确定」就裁错照片。
        if requestCropSwitch(to: id) { return }
        performActivate(id)
    }

    /// 真的换照片：清临时状态、换 currentID、按新照片重算预览。
    func performActivate(_ id: String?) {
        toneControlFocus = nil
        resetCanvasZoom()
        stopSharpDetail()
        stopTargetedMix()
        localPickTask?.cancel()
        localOutlineTask?.cancel()
        localOutline = nil
        finishEditing()
        repairRevision += 1; repairDraft = nil; repairShowingBefore = false
        // 换照片／换图集时把「正在看的版本」一起清掉：否则画布会一直显示上一张的版本图，
        // AI 改图页开着的时候最明显——切了图集画面还是旧照片。
        versionPreview = nil
        let firstSelected = selected.count > 1 && id.map { selectedIDs.contains($0) } == true ? selected.first?.id : id
        let changedPhoto = currentID != firstSelected
        if changedPhoto {
            closeFloatingEdit()
            aiDraft = ""; selectedLayerID = nil; layerError = nil
            assistantHistoryStart = chatMessages.count
            suggestions = []; suggestionSource = "local"
        }
        if changedPhoto || selected.count > 1 { portraitEditingPhotoID = nil }
        if changedPhoto && inspectorTab == "crop" {
            cropEditing = false
            cropDraft = nil
            inspectorTab = lastMainTab
        }
        currentID = firstSelected; clearAnalysis("换照片"); showLocalOverlay(nil); clearRepairSelection(); localRegion = nil
        analysisTask?.cancel(); analysisTask = nil; analysisAssetID = nil; analysisError = nil; analysisLoading = false
        // 裁切框跟着照片一起换：不重置的话，上一张框好的范围会画在新照片上。
        cropDraft = current.map { $0.parameters.crop ?? [0, 0, 1, 1] }
        // 换到新照片时框收起来：这张还没开始裁，别一上来就压着上一张的框。
        cropEditing = false
        guard current != nil else { return }
        styleTiles=[:]
        if current?.ready == true { schedulePreview(); loadStyleTiles(); loadAnalysis() }
    }

    /// 该给「重新识别」而不是继续转圈：问过、没在跑、也没有结果。
    /// 界面上转圈只表示「真有一次识别在路上」，不能拿「没有结果」当「还在算」。
    var analysisNeedsRetry: Bool {
        analysis == nil && analysisError == nil && !analysisLoading
            && analysisAttemptAssetID != nil && analysisAttemptAssetID == current?.assetID
    }

    /// 清掉区域识别结果时一律走这里：记下原因，好查「转圈停不下来」是哪一步造成的。
    func clearAnalysis(_ reason: String) {
        if analysis != nil { analysisClearedBy.append(reason) }
        if analysisClearedBy.count > 12 { analysisClearedBy.removeFirst() }
        analysis = nil
    }

    func loadAnalysis() {
        guard let photo = current, photo.ready else { return }
        // 同一张图正在识别就等它；但超过 45 秒还没回来就当作丢了，重发一次，
        // 不然一次没回来的请求能把面板永久锁在转圈上。
        if analysisTask != nil, analysisAssetID == photo.assetID,
           let started = analysisStartedAt, Date().timeIntervalSince(started) < 45 { return }
        analysisTask?.cancel()
        let requestID = UUID()
        analysisRequestID = requestID
        analysisAssetID = photo.assetID
        analysisAttemptAssetID = photo.assetID
        analysisStartedAt = Date()
        analysisError = nil
        analysisLoading = true
        analysisTask = Task {
            defer {
                if analysisRequestID == requestID {
                    analysisTask = nil; analysisAssetID = nil; analysisLoading = false; analysisStartedAt = nil
                }
            }
            do {
                let response: AnalysisResponse = try await engine.request("analyze", body: ["id": photo.assetID])
                guard !Task.isCancelled, current?.assetID == photo.assetID, analysisRequestID == requestID else { return }
                analysis = response
            } catch {
                guard !Task.isCancelled, current?.assetID == photo.assetID, analysisRequestID == requestID else { return }
                analysisError = error.localizedDescription
            }
        }
    }

    func schedulePreview() {
        previewVersion += 1
        guard previewTask == nil else { return }
        previewTask = Task {
            rendering = true
            defer { previewTask = nil; rendering = false }
            var firstFrame = true
            while !Task.isCancelled {
                if !firstFrame {
                    try? await Task.sleep(for: .milliseconds(16))
                }
                firstFrame = false
                let version = previewVersion
                guard let photo = current else { return }
                do {
                    let start = Date()
                    var previewParams = photo.parameters
                    // 裁切页要看到完整画面（含将被裁掉的部分），框才不会错位。
                    let cropMode = cropPreviewing
                    let edit = editingPhoto == photo.id ? editingOrigin : nil
                    if cropMode { previewParams.crop = nil; previewParams.rotationExpanded = cropExpanded }
                    var request: [String: Any] = ["id": photo.assetID, "params": try EngineClient.object(previewParams),
                                                   "quality": try EngineClient.object(photo.quality)]
                    if edit != nil { request["interactive"] = true }
                    let response: PreviewResponse = try await engine.request("preview", body: request)
                    let stillDragging = edit != nil && editingPhoto == photo.id && editingOrigin == edit
                    if (version == previewVersion || stillDragging), currentID == photo.id, current?.assetID == photo.assetID, cropPreviewing == cropMode,
                       let i = currentIndex, photos[i].quality == photo.quality {
                        photos[i].previewPath = response.preview
                        if !stillDragging, photos[i].parameters.autoDehaze == true { photos[i].parameters.dehazeAmt = response.dehazeAmt }
                        previewMilliseconds = Date().timeIntervalSince(start) * 1000
                        if !batchProgress { status = photo.lookName }
                    }
                } catch { self.error = error.localizedDescription; return }
                if version == previewVersion { return }
            }
        }
    }

    func capture(_ records: [PhotoRecord]) -> [String: EditSnapshot] {
        Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.snapshot) })
    }

    @discardableResult func recordChange(_ label: String, before: [String: EditSnapshot], variant: VariantPreview? = nil) -> UUID? {
        var old: [String: EditSnapshot] = [:], new: [String: EditSnapshot] = [:]
        for (id, origin) in before {
            guard let photo = photos.first(where: { $0.id == id }) else { continue }
            var previous = origin, now = photo.snapshot
            previous.label = label; now.label = label
            if previous != now { old[id] = previous; new[id] = now }
        }
        guard !old.isEmpty else { return nil }
        // 停在历史中途又改：从这里分叉，砍掉之后那条旧分支，历史保持一条线（Lightroom 同款）。
        if let active = activeStepID, let idx = albumSteps.firstIndex(where: { $0.id == active }) {
            if idx < albumSteps.count - 1 { albumSteps.removeSubrange((idx + 1)...) }
        } else if !albumSteps.isEmpty {
            // 停在原始状态（还没任何历史落点）再改：旧历史都作废，从头记。
            albumSteps = []
        }
        var change = WorkspaceChange(label: label, before: old, after: new, variant: variant)
        // 撤销栈只在本次运行有效；改动同时记进图集，重启后左侧「历史」里还能看到、能点回去。
        change.stepID = noteStep(label, after: new)
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        redoChanges = []
        activeStepID = change.stepID
        return change.id
    }

    func beginEditing(_ label: String = "调整参数") {
        guard editingOrigin == nil, let current else { return }
        var origin = current.snapshot; origin.label = label
        editingOrigin = origin; editingPhoto = current.id
    }

    /// 展开「本机细节与塑形」卡片时后台静默预热人脸网格、遮罩与液化权重，消除首次拖动延迟。
    func warmPortraitStudio() {
        guard let photo = current, !photo.isMissing, !controlsBlocked, !chatting, scopedLayer == nil else { return }
        let key = "\(photo.assetID)-\(photo.previewPath ?? "")"
        guard portraitStudioWarmedKey != key else { return }
        portraitStudioWarmedKey = key
        Task {
            struct WarmOut: Decodable { let faces: Int; let ready: Bool }
            _ = try? await engine.request("portrait-studio-warm", body: [
                "id": photo.assetID,
                "params": try EngineClient.object(photo.parameters),
                "quality": try EngineClient.object(photo.quality),
            ]) as WarmOut
        }
    }

    func finishEditing() {
        guard let origin = editingOrigin, let id = editingPhoto else { return }
        editingOrigin = nil; editingPhoto = nil
        recordChange(origin.label, before: [id: origin])
        if currentID == id { schedulePreview() }
    }

    func update(_ body: (inout AdjustmentParameters) -> Void) {
        guard let i = currentIndex else { return }
        let source = photos[i]
        var params = source.parameters; body(&params)
        var prepared = prepareParameters(params, name: "自定义", notes: source.notes, on: source)
        // 保留上一帧，直到新预览就绪，避免拖动时闪回原图。
        prepared.previewPath = source.previewPath
        guard commitPrepared(prepared, expected: source.snapshot) else { return }
        overlay = ""; showOriginal = false; schedulePreview()
    }

    func change(_ label: String, _ body: (inout AdjustmentParameters) -> Void) {
        beginEditing(label); update(body); finishEditing()
    }

    func applySnapshot(_ snapshot: EditSnapshot) {
        guard let i = currentIndex else { return }
        applyStates([photos[i].id: snapshot])
    }

    func applyStates(_ states: [String: EditSnapshot]) {
        let previous = current
        if let previous, let next = states[previous.id], next.assetID != previous.assetID { stopSharpDetail() }
        for i in photos.indices {
            guard let snapshot = states[photos[i].id] else { continue }
            photos[i].assetID = snapshot.assetID; photos[i].parameters = snapshot.parameters
            photos[i].operations = snapshot.operations; photos[i].lookName = snapshot.lookName
            // 先保留当前画面，等目标状态的预览完成后一次切换，避免闪回导入原图。
            photos[i].notes = snapshot.notes
            photos[i].quality = snapshot.quality
        }
        overlay = ""; showOriginal = false; versionPreview = nil
        // 撤销／重做可能把照片换回另一版底图，区域得跟着新画面重新识别；
        // 只清不重新请求的话，「局部调整」会停在一句「正在识别画面区域…」上。
        let hadAnalysis = analysis != nil
        clearAnalysis("撤销或重做")
        schedulePreview()
        if let region = localRegion, let previous, let current {
            if region.hasPrefix("selection-"), current.parameters.manualMasks[region] == nil {
                selectLocalRegion(nil)
            } else if previous.assetID != current.assetID
                        || previous.parameters.geometryAdjustment != current.parameters.geometryAdjustment
                        || previous.parameters.manualMasks[region] != current.parameters.manualMasks[region] {
                selectLocalRegion(region)
            }
        }
        if hadAnalysis { loadAnalysis() }
        if grid { refreshGrid() }
    }

    /// ⌘Z 走这里：光标在输入框里就撤销文字，在画面上就撤销照片／选区。
    /// 以前菜单直接绑 store.undo()，在输入框里按 ⌘Z 撤销的是照片。
    func undoCommand() {
        if revokeText(redo: false) { return }
        undo()
    }

    func redoCommand() {
        if revokeText(redo: true) { return }
        redo()
    }

    private func revokeText(redo: Bool) -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView,
              let manager = text.undoManager else { return false }
        if redo {
            guard manager.canRedo else { return false }
            manager.redo()
        } else {
            guard manager.canUndo else { return false }
            manager.undo()
        }
        return true
    }

    /// Esc：从选区回到 AI 改图，或退出当前局部区域；没处理到就返回 false，把按键让回系统。
    @discardableResult
    func escapeCurrent() -> Bool {
        // 正在写文字：Esc 先收这一段输入，别一下把人弹出这一页。
        if editingAnnotationIndex != nil { finishAnnotationText(); return true }
        if sharpDetailPoint != nil { stopSharpDetail(); return true }
        if floatingEditOpen {
            if repairEnabled && selectionForAI { endFloatingSelection() } else { closeFloatingEdit() }
            return true
        }
        if inspectorTab == "selection" && selectionForAI { finishAISelection(); return true }
        if localRegion != nil { selectLocalRegion(nil); return true }
        return false
    }

    func undo() {
        finishEditing()
        finishAnnotationText()
        guard !importing || !undoBlocked else { return }
        if let last = undoChanges.last, let photoID = last.selectionPhotoID, photoID != currentID {
            status = "请回到编辑这笔内容的照片后撤销"; return
        }
        guard let last = undoChanges.popLast() else { return }
        if let state = last.libraryBefore {
            restoreLibraryWorkspace(state); redoChanges.append(last)
            status = "已撤销：\(last.label)"; return
        }
        // 参考图改动只还原参考图，不动照片参数。
        if let state = last.referenceBefore {
            restoreReferenceState(state)
            redoChanges.append(last)
            status = "已撤销：\(last.label)"
            return
        }
        if last.annotationsBefore != nil || last.selectionBefore != nil {
            if let annotations = last.annotationsBefore {
                aiAnnotations = annotations; activeAnnotationIndex = nil; editingAnnotationIndex = nil
            }
            if let parts = last.selectionBefore {
                selectionParts = parts; selectedMarkIndex = nil
                refreshSelection()
            }
            redoChanges.append(last)
            status = "已撤销：\(last.label)"
            return
        }
        for i in chatMessages.indices where chatMessages[i].changeID == last.id { chatMessages[i].wasUndone = true }
        restoreBatchToneRetry(last, undoing: true)
        redoChanges.append(last); applyStates(last.before)
        if let variant = last.variant, let previous = latestAppliedVariant(in: variant.group) {
            markVariantSelected(previous.variant, changeID: previous.changeID)
        }
        if let stepID = last.stepID { albumSteps.removeAll { $0.id == stepID } }
        activeStepID = stepID(afterUndoing: last)
        syncAlbum()
        status = "已撤销：\(last.label) · \(last.before.count) 张"
    }

    func redo() {
        finishAnnotationText()
        guard !importing || !redoBlocked else { return }
        if let next = redoChanges.last, let photoID = next.selectionPhotoID, photoID != currentID {
            status = "请回到编辑这笔内容的照片后重做"; return
        }
        guard var next = redoChanges.popLast() else { return }
        if let state = next.libraryAfter {
            restoreLibraryWorkspace(state); undoChanges.append(next)
            status = "已重做：\(next.label)"; return
        }
        if let state = next.referenceAfter {
            restoreReferenceState(state)
            undoChanges.append(next)
            status = "已重做：\(next.label)"
            return
        }
        if next.annotationsAfter != nil || next.selectionAfter != nil {
            if let annotations = next.annotationsAfter {
                aiAnnotations = annotations; activeAnnotationIndex = nil; editingAnnotationIndex = nil
            }
            if let parts = next.selectionAfter {
                selectionParts = parts; selectedMarkIndex = nil
                refreshSelection()
            }
            undoChanges.append(next)
            status = "已重做：\(next.label)"
            return
        }
        for i in chatMessages.indices where chatMessages[i].changeID == next.id { chatMessages[i].wasUndone = false }
        restoreBatchToneRetry(next, undoing: false)
        applyStates(next.after)
        if let jumpID = next.jumpStepID {
            // 重做「回到历史某一步」的跳转：不新增历史条目，只在历史里高亮目标那一步。
            activeStepID = jumpID
        } else {
            next.stepID = noteStep(next.label, after: next.after)
            activeStepID = next.stepID
        }
        undoChanges.append(next)
        if let variant = next.variant { markVariantSelected(variant, changeID: next.id) }
        status = "已重做：\(next.label) · \(next.after.count) 张"
    }

    /// 撤销某一步之后，当前画面停在历史里的哪一步（用于高亮）。
    private func stepID(afterUndoing last: WorkspaceChange) -> String? {
        // 撤销「跳转」：回到跳转前所在那一步
        if last.jumpStepID != nil { return last.fromStepID }
        // 撤销普通改动：回到栈顶那一步的落点（普通改动的 stepID，或跳转的目标步骤）
        if let prev = undoChanges.last { return prev.jumpStepID ?? prev.stepID }
        return nil
    }

    func snapshot() {
        finishEditing()
        guard let i = currentIndex else { return }
        var snapshot = photos[i].snapshot
        snapshot.label = "快照 " + Date().formatted(date: .omitted, time: .shortened)
        photos[i].snapshots.append(snapshot)
        status = "已保存当前照片快照"
    }

    func restoreSnapshot(_ snapshot: EditSnapshot) {
        beginEditing("恢复快照"); applySnapshot(snapshot); finishEditing()
    }

    /// ←/→：按图集里的顺序换上一张／下一张，到头就停住不绕圈。
    func stepPhoto(_ delta: Int) {
        let visible = visiblePhotos
        guard visible.count > 1 else { return }
        let index = visible.firstIndex { $0.id == currentID } ?? 0
        let target = min(max(index + delta, 0), visible.count - 1)
        guard target != index else { return }
        selectPhoto(visible[target].id, modifiers: [])
    }

    /// ⌫：删掉最后一笔选区；没选区时把按键让回给系统。
    @discardableResult func deleteLastSelectionPart() -> Bool {
        guard !selectionParts.isEmpty else { return false }
        undoSelectionPart()
        status = "已删掉最后一笔选区 · ⌘Z 可以找回"
        return true
    }

    func selectPhoto(_ id: String, modifiers: NSEvent.ModifierFlags) {
        // 点选照片时释放聊天框等文字焦点，确保 ←/→ 方向键立刻可以切图（测试环境 NSApp 可能为 nil）。
        NSApp?.keyWindow?.makeFirstResponder(nil)
        // 裁切还没应用：先问，别把选中态也一起改掉，取消时要能原样退回来。
        if requestCropSwitch(to: id) { return }
        let visible = modifiers.contains(.shift) ? visiblePhotos : []
        if modifiers.contains(.shift), let start = visible.firstIndex(where: { $0.id == currentID }),
           let end = visible.firstIndex(where: { $0.id == id }) {
            let range = Set(visible[min(start, end)...max(start, end)].map(\.id))
            selectedIDs = modifiers.contains(.command) ? selectedIDs.intersection(visible.map(\.id)).union(range) : range
        } else if modifiers.contains(.command) {
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        } else { selectedIDs = [id] }
        let first = selected.first?.id
        activate(selected.count > 1 ? first : (selectedIDs.contains(id) ? id : first))
    }
}
