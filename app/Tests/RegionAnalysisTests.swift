import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct RegionAnalysisTests {
    @Test func compareReplacesOriginalAndClearsHiddenOverlay() {
        let store = WorkspaceStore(engine: EngineClient(root: URL(fileURLWithPath: "/nonexistent-suitone-test")))
        let photo = ImportedPhoto(id: "photo", path: "/unused", name: "photo", thumbnail: "", original: "", width: 1, height: 1, similarTo: nil)
        store.photos = [PhotoRecord(imported: photo, assetID: photo.id)]
        store.currentID = photo.id
        store.toggleOriginal()
        store.toggleCompare()
        #expect(store.splitCompare && !store.showOriginal)
        store.toggleOriginal()
        #expect(store.showOriginal && !store.splitCompare)
        store.overlay = "sky"
        store.toggleCompare()
        #expect(store.splitCompare && !store.showOriginal && store.overlay.isEmpty)
        store.toggleCompare()
        #expect(!store.splitCompare)
        store.inspectorTab = "crop"
        #expect(!store.compareAvailable)
    }

    @Test func failedAnalysisCanBeRetriedAndDoesNotRestartInFlight() async {
        let store = WorkspaceStore(engine: EngineClient(root: URL(fileURLWithPath: "/nonexistent-suitone-test")))
        let photo = ImportedPhoto(id: "photo", path: "/unused", name: "photo", thumbnail: "", original: "", width: 1, height: 1, similarTo: nil)
        var record = PhotoRecord(imported: photo, assetID: photo.id)
        record.ready = true
        store.photos = [record]; store.currentID = photo.id
        store.loadAnalysis()
        let request = store.analysisRequestID
        store.loadAnalysis()
        #expect(store.analysisRequestID == request)
        await store.analysisTask?.value
        #expect(store.analysis == nil)
        #expect(store.analysisError != nil)
        #expect(store.analysisTask == nil)
        store.loadAnalysis()
        #expect(store.analysisError == nil)
        #expect(store.analysisRequestID != request)
        await store.analysisTask?.value
        #expect(store.analysisError != nil)
    }

    // MARK: 调色不该重认区域

    private func seed(ready: Bool = false, assetID: String = "asset-1") -> (WorkspaceStore, PhotoRecord) {
        let store = WorkspaceStore(engine: EngineClient(root: URL(fileURLWithPath: "/nonexistent-suitone-test")))
        let photo = ImportedPhoto(id: "photo", path: "/unused", name: "photo", thumbnail: "", original: "",
                                  width: 1, height: 1, similarTo: nil)
        var record = PhotoRecord(imported: photo, assetID: assetID)
        record.ready = ready
        store.photos = [record]; store.currentID = photo.id
        return (store, record)
    }

    private var sampleAnalysis: AnalysisResponse {
        AnalysisResponse(regions: ["sky": RegionInfo(area: 0.4, confidence: 0.9, available: true)],
                         overlays: [:], cacheHit: true, analysisMs: 1, inferenceCount: 0)
    }

    /// 参考图匹配、套风格都只是改参数，画面没换：区域识别结果要留着，不能重新识别一遍。
    @Test func colourOnlyChangeKeepsRecognisedRegions() {
        let (store, record) = seed()
        store.analysis = sampleAnalysis
        var prepared = record
        prepared.parameters.exposure = 0.6
        prepared.lookName = "参考匹配"
        #expect(store.commitPrepared(prepared, expected: record.snapshot))
        #expect(store.analysis != nil)
        #expect(store.analysisClearedBy.isEmpty)
    }

    /// 换了底图（移除杂物、AI 生成）才需要重认，而且清了就必须马上重新请求，
    /// 不能只清不请求——那会留下一个永远转圈的面板。
    @Test func newBaseImageDropsRegionsAndAsksAgain() {
        let (store, record) = seed(ready: true)
        store.analysis = sampleAnalysis
        var prepared = record
        prepared.assetID = "asset-2"
        #expect(store.commitPrepared(prepared, expected: record.snapshot))
        #expect(store.analysis == nil)
        #expect(store.analysisClearedBy.contains("换了底图"))
        #expect(store.analysisAttemptAssetID == "asset-2")
    }

    /// ⌘Z 回到之前的状态：底图可能换回去了，同样要重新问一次区域。
    @Test func undoAsksForRegionsAgain() {
        let (store, record) = seed(ready: true)
        store.analysis = sampleAnalysis
        store.applyStates([record.id: record.snapshot])
        #expect(store.analysis == nil)
        #expect(store.analysisAttemptAssetID == record.assetID)
    }

    /// 转圈只表示「有一次识别在跑」；问过、停了、又没结果时该给「重新识别」。
    @Test func retryOnlyAfterAnAskThatLeftNothing() {
        let (store, _) = seed()
        store.analysis = sampleAnalysis
        store.analysisAttemptAssetID = "asset-1"
        store.clearAnalysis("测试清空")
        #expect(store.analysisNeedsRetry)

        store.analysisLoading = true
        #expect(!store.analysisNeedsRetry)   // 正在跑就别催
        store.analysisLoading = false

        store.analysisAttemptAssetID = "asset-0"
        #expect(!store.analysisNeedsRetry)   // 上一张照片的问过记录不算数
    }
}
