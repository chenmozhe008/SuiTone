import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct CullPortraitInteractionTests {
    @Test func backgroundSettingIsOptInAndAlbumScoped() {
        let store = WorkspaceStore()
        store.currentAlbumID = "one"
        #expect(!store.cullBackgroundEnabled)
        #expect(!store.showCull)
        store.setCullBackground(true)
        #expect(store.cullBackgroundEnabled)
        #expect(!store.showCull)
        store.currentAlbumID = "two"
        #expect(!store.cullBackgroundEnabled)
        store.currentAlbumID = "one"
        #expect(store.cullBackgroundEnabled)
        store.setCullBackground(false)
        #expect(!store.cullBackgroundEnabled)
        #expect(!store.showCull)
    }

    @Test func expressionDoesNotAffectDefaultScoreOrAutomaticallyReject() {
        func metric(_ score: Double) -> CullMetrics {
            CullMetrics(focus: 350, faces: [
                CullFace(box: [0.2,0.2,0.6,0.5], blink: 0.07, focus: 340, crop: nil,
                         expression: .init(score: score, tags: ["供复看"]))],
                eyesChecked: true, highlight: 0.03, shadow: 0.03, median: 117, time: nil, bits: [],
                qualityHints: ["疑似大幅拖影"])
        }
        let smiling = metric(0.30), talking = metric(-0.22)
        var criteria = CullCriteria()
        #expect(CullDecider.score(smiling, criteria: criteria) == CullDecider.score(talking, criteria: criteria))
        criteria.considerExpression = true
        #expect(CullDecider.score(smiling, criteria: criteria) > CullDecider.score(talking, criteria: criteria))
        #expect(CullDecider.reasons(talking, criteria: criteria, medianFocus: 350).reasons.isEmpty)
    }
}
