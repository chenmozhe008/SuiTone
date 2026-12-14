import AppKit
import Foundation
import Testing
@testable import PhotoEdit

/// 标记、筛选和分组同步。
@MainActor @Suite struct BatchWorkflowTests {
    @Test func batchToneSummaryReportsMissingExposureMatches() {
        var card = BatchToneCard(sourcePhotoID: "a", sourceName: "a", sourceParams: .init(), fitIDs: [], mismatchItems: [])
        #expect(card.resultSummary == "没有照片被修改")
        card.appliedCount = 3
        for missing in 1...3 {
            card.exposureMatchedCount = 3 - missing
            #expect(card.resultSummary.contains("\(missing) 张未匹配曝光"))
        }
        card.exposureMatchedCount = 3
        #expect(card.resultSummary.contains("已自动匹配曝光"))
    }

    @Test func portraitHandoffTracksTheEditedPhotoAndSupportsUndo() {
        let s = store(["a", "b"])
        s.photos[0].ready = true
        s.analysisAttemptAssetID = "a"
        s.analysis = AnalysisResponse(regions: ["face-light": RegionInfo(area: 0.2, confidence: 1, available: true)],
                                      overlays: [:], cacheHit: false, analysisMs: 1, inferenceCount: 1)
        let original = s.photos[0].snapshot
        s.photos[0].parameters.faceLight = 0.75
        let change = s.recordChange("人脸补光", before: ["a": original])
        let message = ChatMessage(role: "assistant", text: "", changeID: change)
        #expect(s.portraitChange(for: message))
        s.openPortraitControls()
        #expect(s.portraitEditingPhotoID == "a" && s.inspectorTab == "adjust")
        s.change("手动补光") { $0.faceLight = 0.25 }
        s.change("色温") { $0.temperature = 0.2 }
        #expect(s.current?.parameters.faceLight == 0.25)
        s.undo()
        #expect(s.current?.parameters.faceLight == 0.25 && s.current?.parameters.temperature == 0)
        s.selectPhoto("b", modifiers: [])
        #expect(!s.portraitChange(for: message) && s.portraitEditingPhotoID == nil)
    }

    @Test func portraitControlsNeedACurrentFaceAndCloseWhenAlbumsChange() {
        let s = store(["person", "venue"])
        s.photos[0].ready = true
        #expect(!s.canEditPortrait)
        s.openPortraitControls()
        #expect(s.portraitEditingPhotoID == nil)
        s.analysisAttemptAssetID = "person"
        s.analysis = AnalysisResponse(regions: ["face-light": RegionInfo(area: 0.2, confidence: 1, available: true)],
                                      overlays: [:], cacheHit: false, analysisMs: 1, inferenceCount: 1)
        #expect(s.canEditPortrait)
        s.openPortraitControls()
        #expect(s.portraitEditingPhotoID == "person")
        s.overlay = "face-light"
        s.resetAlbumConversation()
        #expect(s.portraitEditingPhotoID == nil && s.overlay.isEmpty)
        s.selectPhoto("venue", modifiers: [])
        #expect(!s.canEditPortrait && s.overlay.isEmpty)
    }

    @Test func skinCorrectionOpensPortraitControlsAndCanBeUndone() {
        let s = store(["person"])
        s.photos[0].ready = true
        s.analysisAttemptAssetID = "person"
        s.analysis = AnalysisResponse(regions: ["face-light": RegionInfo(area: 0.2, confidence: 1, available: true)],
                                      overlays: [:], cacheHit: false, analysisMs: 1, inferenceCount: 1)
        let original = s.photos[0].snapshot
        s.photos[0].parameters.skinDeyellow = 0.35
        let change = s.recordChange("肤色去黄", before: ["person": original])
        let message = ChatMessage(role: "assistant", text: "", changeID: change)
        #expect(s.portraitChange(for: message))
        s.openPortraitControls()
        #expect(s.portraitEditingPhotoID == "person")
        s.undo()
        #expect(s.current?.parameters.skinDeyellow == 0)
    }

    private func store(_ names: [String]) -> WorkspaceStore {
        let store = WorkspaceStore(engine: EngineClient(root: URL(fileURLWithPath: NSTemporaryDirectory())))
        store.libraryDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("batch-\(UUID().uuidString)")
        store.photos = names.map { name in
            let path = "/tmp/" + name
            return PhotoRecord(imported: ImportedPhoto(id: name, path: path, name: name + ".jpg", thumbnail: path, original: path, width: 10, height: 10, similarTo: nil), assetID: name)
        }
        store.currentID = store.photos.first?.id
        store.selectedIDs = Set(store.photos.prefix(1).map(\.id))
        return store
    }

    @Test func shiftRangeAndFilterSwitchDoNotTargetHiddenPhotos() {
        let s = store(["a", "hidden", "c", "d"])
        for i in [0, 2, 3] { s.photos[i].starred = true }
        s.selectedIDs = ["a", "hidden", "d"]
        s.setPhotoFilter(.picked)
        #expect(s.selectedIDs == ["a", "d"])
        s.selectPhoto("c", modifiers: [.shift])
        #expect(s.selectedIDs == ["a", "c"])
        #expect(s.targets.map(\.id) == ["a", "c"])
        s.selectPhoto("d", modifiers: [.shift, .command])
        #expect(s.selectedIDs == ["a", "c", "d"])
        s.setPhotoFilter(.excluded)
        #expect(s.currentID == nil && s.targets.isEmpty)
        s.setPhotoFilter(.picked)
        #expect(s.currentID == "a" && s.targets.map(\.id) == ["a"])
    }

    @Test func importSummaryOnlyReportsNewAndUnavailablePhotos() {
        #expect(WorkspaceStore.importSummary(added: 2, duplicates: 1, failures: 1)
            == "照片已导入 · 2 张 · 1 张已在图集中 · 1 项未能读取")
        #expect(WorkspaceStore.importSummary(added: 0, duplicates: 1, failures: 0, reference: true)
            == "没有新增参考图 · 1 张已在参考图中")
        #expect(WorkspaceStore.importSummary(added: 0, duplicates: 0, failures: 1)
            == "未能导入照片 · 1 项未能读取")
        #expect(WorkspaceStore.importSummary(added: 0, duplicates: 0, failures: 0)
            == "没有找到可导入的照片")
    }

    @Test func marksMoveBetweenFiltersAndClear() {
        let s = store(["a", "b", "c"])
        s.mark(picked: true, excluded: false)
        #expect(s.photoCount(.picked) == 1 && s.photoCount(.unmarked) == 2)
        s.mark(picked: false, excluded: true)
        #expect(s.photoCount(.picked) == 0 && s.photoCount(.excluded) == 1)
        s.mark(picked: false, excluded: false)
        #expect(s.photoCount(.unmarked) == 3)
    }

    @Test func markingUnderAFilterAdvancesToTheNextMatch() {
        let s = store(["a", "b", "c"])
        s.setPhotoFilter(.unmarked)
        s.mark(picked: true, excluded: false)
        #expect(s.currentID == "b")
        #expect(s.visiblePhotos.map(\.id) == ["b", "c"])
    }

    @Test func excludedSelectionCanBeRestoredAsABatch() {
        let s = store(["a", "b", "c"])
        s.selectedIDs = ["a", "b"]
        s.mark(picked: false, excluded: true)
        #expect(s.photoCount(.excluded) == 2)
        s.mark(picked: false, excluded: false)
        #expect(s.photoCount(.excluded) == 0)
    }

    @Test func stepPhotoOnlyWalksVisiblePhotos() {
        let s = store(["a", "b", "c"])
        s.photos[1].excluded = true
        s.setPhotoFilter(.unmarked)
        s.stepPhoto(1)
        #expect(s.currentID == "c")
    }

    @Test func syncCopiesOnlyChosenGroupsAndKeepsOwnCrop() {
        let s = store(["a", "b"])
        s.photos[0].parameters.contrast = 0.4
        s.photos[0].parameters.temperature = 0.3
        s.photos[0].parameters.crop = [0, 0, 1, 0.5]
        s.photos[1].parameters.crop = [0, 0, 0.5, 1]
        s.photos[0].lookName = "人像胶片"
        s.photos[1].lookName = "原图"
        s.selectedIDs = ["a", "b"]
        s.synchronize([.light])
        #expect(s.photos[1].parameters.contrast == 0.4)
        #expect(s.photos[1].parameters.temperature == 0)
        #expect(s.photos[1].parameters.crop == [0, 0, 0.5, 1])
        #expect(s.photos[1].lookName == "原图")
    }

    @Test func wholeLookSyncCarriesTheLookName() {
        let s = store(["a", "b"])
        s.photos[0].lookName = "人像胶片"
        s.selectedIDs = ["a", "b"]
        s.synchronize([.light, .color, .look])
        #expect(s.photos[1].lookName == "人像胶片")
    }

    @Test func regionSyncKeepsTheTargetsOwnManualSelection() {
        let s = store(["a", "b"])
        var own = LocalAdjustment(); own.exposure = 0.5
        var sky = LocalAdjustment(); sky.temperature = 0.2
        s.photos[1].parameters.local["selected"] = own
        s.photos[0].parameters.local["sky"] = sky
        s.selectedIDs = ["a", "b"]
        s.synchronize([.regions])
        #expect(s.photos[1].parameters.local["sky"]?.temperature == 0.2)
        #expect(s.photos[1].parameters.local["selected"]?.exposure == 0.5)
    }

    @Test func pasteAppliesCopiedSettingsToTheCurrentPhoto() {
        let s = store(["a", "b"])
        s.syncGroups = [.color]
        s.photos[0].parameters.temperature = 0.3
        s.copySettings()
        s.selectedIDs = ["b"]; s.currentID = "b"
        s.pasteSettings()
        #expect(s.photos[1].parameters.temperature == 0.3)
    }

    @Test func exportOptionsRoundTripAndOldRecipesKeepDefaults() throws {
        var options = ExportOptions()
        options.quality = 80; options.longEdge = 2048; options.sharpen = "screen"; options.psdDepth = 16
        options.rename = ExportRename(text: "作品", start: 7); options.subfolder = "成片"
        options.watermark = ExportWatermark(text: "SuiTone")
        let decoded = try JSONDecoder().decode(ExportOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
        let old = try JSONDecoder().decode(ExportOptions.self, from: Data(#"{"format":"png","infoBar":true,"place":"西吉"}"#.utf8))
        #expect(old.quality == 94 && old.psdDepth == 8 && old.longEdge == 0 && old.metadata && old.rename == nil && old.infoBar)
    }

    @Test func exportOptionsReachTheEngineInItsKeys() throws {
        var options = ExportOptions(); options.longEdge = 1000; options.onConflict = "skip"; options.maxFileKb = 500; options.psdDepth = 16
        let object = try EngineClient.object(options)
        #expect(object["max_file_kb"] as? Int == 500)
        #expect(object["psd_depth"] as? Int == 16)
        #expect(object["long_edge"] as? Int == 1000)
        #expect(object["on_conflict"] as? String == "skip")
    }

    @Test func userPresetsAddSelectAndRemove() {
        let s = store(["a"])
        s.exportPresets = []
        s.exportOptions.quality = 70
        s.addExportPreset(named: "  小图  ")
        #expect(s.exportPresets.map(\.name) == ["小图"] && s.selectedExportPreset == s.exportPresets[0].id)
        s.selectExportPreset(ExportPreset.builtins[2])
        #expect(s.exportOptions.format == "png")
        s.selectExportPreset(s.exportPresets[0])
        #expect(s.exportOptions.quality == 70)
        s.removeSelectedExportPreset()
        #expect(s.exportPresets.isEmpty && s.selectedExportPreset == ExportPreset.builtins[0].id)
    }

    @Test func exportSummaryStatesSkippedAndFailed() {
        let result = ExportResponse(directory: "/tmp", files: ["a"], lutNote: "", failed: [ExportFailure(name: "b", error: "x")], skipped: 2)
        #expect(WorkspaceStore.exportSummary(result) == "已导出 1 张，跳过已有 2 张，失败 1 张")
    }

    @Test func autoImportWaitsUntilAFileStopsGrowing() {
        let seen: Set<String> = ["old.jpg"]
        #expect(WorkspaceStore.readyPaths(current: ["old.jpg": 9, "a.jpg": 10], previous: ["old.jpg": 9, "a.jpg": 5], seen: seen).isEmpty)
        #expect(WorkspaceStore.readyPaths(current: ["a.jpg": 10], previous: ["a.jpg": 10], seen: seen) == ["a.jpg"])
        #expect(WorkspaceStore.readyPaths(current: ["a.jpg": 0], previous: ["a.jpg": 0], seen: seen).isEmpty)
        #expect(WorkspaceStore.readyPaths(current: ["old.jpg": 9], previous: ["old.jpg": 9], seen: seen).isEmpty)
    }

    @Test func folderScanIncludesSubfoldersButNotUploadedOnes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        let nested = folder.appendingPathComponent("子目录")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1, 2]).write(to: folder.appendingPathComponent("a.JPG"))
        try Data([1]).write(to: folder.appendingPathComponent("b.txt"))
        try Data([1]).write(to: nested.appendingPathComponent("c.jpg"))
        let done = folder.appendingPathComponent("已上传")
        try FileManager.default.createDirectory(at: done, withIntermediateDirectories: true)
        try Data([1]).write(to: done.appendingPathComponent("d.jpg"))
        let found = WorkspaceStore.folderPhotos(folder.path)
        #expect(Set(found.keys.map { ($0 as NSString).lastPathComponent }) == ["a.JPG", "c.jpg"])
    }

    private func metrics(focus: Double = 500, blink: [Double] = [], highlight: Double = 0.01, faceFocus: Double? = nil) -> CullMetrics {
        CullMetrics(focus: focus, faces: blink.map { CullFace(box: [0, 0, 1, 1], blink: $0, focus: faceFocus, crop: nil) }, eyesChecked: true,
                    highlight: highlight, shadow: 0, median: 120, time: nil, bits: [])
    }

    @Test func oneClosedFaceInAGroupPhotoRejectsIt() {
        let open = metrics(blink: [0.05])
        var uncertain = open
        uncertain.faces.append(CullFace(box: [0, 0, 1, 1], blink: nil, focus: nil, crop: nil))
        uncertain.eyesChecked = false
        let result = CullDecider.decide(ids: ["a", "b"], metrics: ["a": metrics(blink: [0.05, 0.6]), "b": uncertain], groups: [:], criteria: CullCriteria())
        #expect(result["a"]?.pick == false && result["a"]?.reasons == [.closedEyes] && result["a"]?.closedFaces.count == 1)
        #expect(result["b"]?.pick == true)
        #expect(CullDecider.score(open, criteria: CullCriteria()) == CullDecider.score(uncertain, criteria: CullCriteria()))
    }

    @Test func sensitivityMovesTheBlinkLine() {
        var strict = CullCriteria(); strict.eyeSensitivity = 1
        var loose = CullCriteria(); loose.eyeSensitivity = 0
        let item = ["a": metrics(blink: [0.35])]
        #expect(CullDecider.decide(ids: ["a"], metrics: item, groups: [:], criteria: strict)["a"]?.pick == false)
        #expect(CullDecider.decide(ids: ["a"], metrics: item, groups: [:], criteria: loose)["a"]?.pick == true)
    }

    @Test func closedEyesSettingAlsoControlsTheBurstScore() {
        let open = metrics(focus: 300, blink: [0.05])
        let sharp = metrics(focus: 900, blink: [0.75])
        var criteria = CullCriteria()
        let photos = ["a": open, "b": sharp]
        let burst = ["a": 0, "b": 0]
        #expect(CullDecider.decide(ids: ["a", "b"], metrics: photos, groups: burst, criteria: criteria)["a"]?.pick == true)
        criteria.closedEyes = false
        #expect(CullDecider.decide(ids: ["a", "b"], metrics: photos, groups: burst, criteria: criteria)["b"]?.pick == true)
    }

    @Test func exposureChecksAreOptionalAndMoreTolerantForRawPhotos() {
        let jpeg = metrics(highlight: 0.42)
        var raw = jpeg
        raw.isRaw = true
        var criteria = CullCriteria()
        #expect(CullDecider.reasons(jpeg, criteria: criteria, medianFocus: 500).reasons.isEmpty)
        criteria.exposure = true
        #expect(CullDecider.reasons(jpeg, criteria: criteria, medianFocus: 500).reasons == [.overexposed])
        #expect(CullDecider.reasons(raw, criteria: criteria, medianFocus: 500).reasons.isEmpty)
    }

    @Test func aNewAlbumStartsWithItsOwnConversation() {
        let store = WorkspaceStore()
        store.chatMessages = [ChatMessage(role: "user", text: "把海面调亮")]
        store.chatDraft = "继续调天空"
        store.resetAlbumConversation()
        #expect(store.chatMessages.isEmpty && store.chatDraft.isEmpty)
        store.resetAlbumConversation(saved: [SavedChatMessage(role: "user", text: "发言照片")])
        #expect(store.chatMessages.map(\.text) == ["发言照片"])
        #expect(store.assistantHistoryStart == 1)
    }

    @Test func switchingAStyleKeepsLaterHandEdits() throws {
        let store = WorkspaceStore()
        let baseline = AdjustmentParameters()
        var proposed = baseline
        proposed.temperature = 0.12
        proposed.highlights = -0.25
        var handEdited = baseline
        handEdited.temperature = -0.08
        handEdited.crop = [0.1, 0.1, 0.8, 0.8]
        let result = try store.mergeVariant(proposed, from: baseline, into: handEdited)
        #expect(result.temperature == -0.08)
        #expect(result.highlights == -0.25)
        #expect(result.crop == handEdited.crop)
    }

    @Test func blurIsJudgedAgainstTheBatch() {
        let items = ["a": metrics(focus: 900), "b": metrics(focus: 800), "c": metrics(focus: 700), "d": metrics(focus: 40)]
        let result = CullDecider.decide(ids: ["a", "b", "c", "d"], metrics: items, groups: [:], criteria: CullCriteria())
        #expect(result["d"]?.reasons == [.blurry])
        #expect(result["a"]?.pick == true && result["c"]?.pick == true)
    }

    @Test func burstKeepsOnlyTheBestAndNeverPicksAFlaggedOne() {
        let items = ["a": metrics(focus: 300, blink: [0.05], faceFocus: 100), "b": metrics(focus: 900, blink: [0.05], faceFocus: 400), "c": metrics(focus: 950, blink: [0.7], faceFocus: 500)]
        let result = CullDecider.decide(ids: ["a", "b", "c"], metrics: items, groups: ["a": 0, "b": 0, "c": 0], criteria: CullCriteria())
        #expect(result["b"]?.pick == true)
        #expect(result["a"]?.reasons == [.notBest])
        #expect(result["c"]?.reasons == [.closedEyes])
    }

    @Test func aBurstWithOnlyBadShotsDoesNotForceAWinner() {
        let items = ["a": metrics(blink: [0.7]), "b": metrics(blink: [0.8])]
        let result = CullDecider.decide(ids: ["a", "b"], metrics: items, groups: ["a": 0, "b": 0], criteria: CullCriteria())
        #expect(result["a"]?.pick == false && result["b"]?.pick == false)
    }

    @Test func applyingLeavesManualMarksAlone() {
        let s = store(["a", "b", "c"])
        s.photos[0].starred = true
        s.applyCull(["a": false, "b": false, "c": true])
        #expect(s.photos[0].starred && !s.photos[0].excluded)
        #expect(s.photos[1].excluded && s.photos[2].starred)
    }

    @Test func capsLockAdvancesAfterMarking() {
        let s = store(["a", "b"])
        s.mark(picked: true, excluded: false, advance: true)
        #expect(s.currentID == "b" && s.photos[0].starred)
    }

    @Test func presetFileTravelsToAnotherMachineWithoutTheLocalLogoPath() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("p-\(UUID().uuidString).suiexport")
        defer { try? FileManager.default.removeItem(at: file) }
        let a = store(["a"])
        a.exportOptions.longEdge = 1200; a.exportOptions.rename = ExportRename(text: "片", start: 3)
        a.exportOptions.watermark = ExportWatermark(text: "随心", logo: "/不存在/logo.png")
        try a.saveExportPreset(named: "小图", to: file)
        let b = store(["a"]); b.exportPresets = []
        try b.loadExportPreset(from: file)
        #expect(b.exportPresets.first?.name == "小图")
        #expect(b.exportOptions.longEdge == 1200 && b.exportOptions.rename?.start == 3)
        #expect(b.exportOptions.watermark?.text == "随心" && b.exportOptions.watermark?.logo == nil)
        #expect(b.selectedExportPreset == b.exportPresets.first?.id)
        b.exportPresets = []; b.selectedExportPreset = ExportPreset.builtins[0].id
        UserDefaults.standard.removeObject(forKey: WorkspaceStore.exportPresetsKey)
    }

    @Test func aBrokenPresetOrStyleFileIsRejected() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("不是预设".utf8).write(to: file)
        let s = store(["a"]); s.exportPresets = []
        #expect(throws: (any Error).self) { try s.loadExportPreset(from: file) }
        #expect(throws: (any Error).self) { try s.loadStyleFile(from: file) }
        #expect(s.exportPresets.isEmpty)
    }

    @Test func styleFileCarriesLookButNotThisPhotosCropOrSelection() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID().uuidString).suistyle")
        defer { try? FileManager.default.removeItem(at: file) }
        let a = store(["a"])
        a.photos[0].parameters.contrast = 0.4; a.photos[0].parameters.crop = [0, 0, 0.5, 0.5]
        a.photos[0].parameters.local["selection-1"] = LocalAdjustment()
        try a.saveStyleFile(to: file)
        let decoded = try JSONDecoder().decode(MyStyle.self, from: Data(contentsOf: file))
        #expect(decoded.parameters.contrast == 0.4 && decoded.parameters.crop == nil)
        #expect(decoded.parameters.local["selection-1"] == nil)
        #expect(decoded.name == file.deletingPathExtension().lastPathComponent)
    }

    @Test func webImportNeverOverwritesAndStripsPaths() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(WebImportController.uniqueDestination(in: folder, suggested: "../../evil.jpg").lastPathComponent == "evil.jpg")
        try Data([1]).write(to: folder.appendingPathComponent("a.jpg"))
        #expect(WebImportController.uniqueDestination(in: folder, suggested: "a.jpg").lastPathComponent == "a-2.jpg")
    }

    @Test func webImportTakesPhotosAndUnpacksZipsButIgnoresOtherFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString)")
        let inner = folder.appendingPathComponent("album")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1]).write(to: inner.appendingPathComponent("one.JPG"))
        try Data([1]).write(to: inner.appendingPathComponent("two.cr3"))
        try Data([1]).write(to: inner.appendingPathComponent("note.txt"))
        let zip = folder.appendingPathComponent("album.zip")
        let pack = Process(); pack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        pack.arguments = ["-c", "-k", inner.path, zip.path]
        try pack.run(); pack.waitUntilExit()
        let names = WebImportController.photos(from: zip).map { ($0 as NSString).lastPathComponent }
        #expect(names.sorted() == ["one.JPG", "two.cr3"])
        #expect(WebImportController.photos(from: inner.appendingPathComponent("one.JPG")).count == 1)
        #expect(WebImportController.photos(from: inner.appendingPathComponent("note.txt")).isEmpty)
    }

    @Test func loginAddressesAreRecognisedByPathOnly() {
        #expect(WebImportController.looksLikeLogin("https://work.pailixiang.com/login?fromurl=%2Fworkpanel"))
        #expect(!WebImportController.looksLikeLogin("https://work.pailixiang.com/workpanel"))
        #expect(!WebImportController.looksLikeLogin("https://work.pailixiang.com/abm/photo/1?from=login"))
    }
}
