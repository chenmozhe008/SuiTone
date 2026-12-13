import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct PhotoLiveWorkflowTests {
    @Test func safeDefaultsDoNotListenOrPublish() {
        let settings=PhotoLiveSettings()
        #expect(settings.mode == .smart)
        #expect(settings.incoming.isEmpty)
        #expect(settings.destination.isEmpty)
        #expect(!settings.allowPublish)
        #expect(!settings.includeExisting)
    }

    @Test func queueDoesNotConfuseStagedWithExternalUpload() throws {
        let response = """
        {"running":true,"paused":false,"active":1,"items":[
        {"id":"a","relative":"A.JPG","status":"review","flags":["闭眼"]},
        {"id":"b","relative":"B.JPG","status":"local_ready"},
        {"id":"c","relative":"C.JPG","status":"exported","output":"C.JPG"},
        {"id":"d","relative":"D.JPG","status":"failed","delivery":"照片未传完"}]}
        """
        let store=WorkspaceStore()
        store.photoLiveState=try JSONDecoder().decode(PhotoLiveState.self,from:Data(response.utf8))
        #expect(store.photoLiveReview.map(\.name) == ["A.JPG"])
        #expect(store.photoLiveLocallyExported == 2)
        #expect(store.photoLiveState.items.last?.delivery == "照片未传完")
        #expect(store.photoLiveState.items.first?.preview == nil)
    }
}
