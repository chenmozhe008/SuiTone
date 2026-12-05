import Foundation
import Testing
@testable import PhotoEdit

@MainActor @Suite struct BatchToneTests {
    @Test func naturalLanguageDistinguishesScopeAndSampleIntent() {
        #expect(BatchToneRequest.interpret("整场统一一下") == .chooseSample(.album))
        #expect(BatchToneRequest.interpret("把这张给同组其他照片") == .useSample(.similar))
        #expect(BatchToneRequest.interpret("把样张色调套到我选的照片") == .useSample(.selection))
        #expect(BatchToneRequest.interpret("把这套色调应用到全部") == .useSample(.album))
        #expect(BatchToneRequest.interpret("只给我选中的统一色调") == nil)
        #expect(BatchToneRequest.explicitlySelected("只动我选的，把阴影稍微提亮"))
        #expect(BatchToneRequest.interpret("把样张套到整组，除了人像") == .ambiguousScope)
        #expect(BatchToneRequest.interpret("把这张发给同组其他照片") == .ambiguousScope)
    }

    @Test func newDirectionUsesOneRepresentativeThenProposesTheBatch() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("tmp/tone-representative-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fixture) }
        let engineFolder = fixture.appendingPathComponent("engine")
        try FileManager.default.createDirectory(at: engineFolder, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = .withoutEscapingSlashes
        let pythonPath = String(decoding: try encoder.encode(root.appendingPathComponent("engine").path), as: UTF8.self)
        let script = """
        import json, os, sys
        sys.path.insert(0, \(pythonPath))
        import assistant, service
        assistant.executable=lambda provider: '/fake/claude'
        def overview(self, ids):
            names={self.asset(key).path.stem:key for key in ids}
            assert set(names)=={'street','portrait','second'}
            return {'scenes':[{'scene':'portrait','count':2,'asset_id':names['portrait']},
                              {'scene':'landscape','count':1,'asset_id':names['street']}],'skipped':0}
        def fit(self,source,ids):
            assert self.asset(source).path.stem=='portrait'
            return {'results':[dict(id=key,fit=self.asset(key).path.stem=='second',reason='场景不同') for key in ids]}
        def invoke(self,provider,prompt,cancel,images):
            context=json.loads(prompt.splitlines()[-1])
            assert len(context['targets'])==len(context['images'])==len(images)==1
            assert context['album_summary']==dict(total=4,selected=1,adjusted=1,unavailable=1,scenes=dict(portrait=2,landscape=1))
            key=context['targets'][0]['id']
            assert self.engine.asset(key).path.stem=='portrait'
            return dict(reply='两个可对比的方向',selection='none',actions=[],variants=[
                dict(id=key,title=title,preset='keep',operations=[],adjustments=[dict(parameter='temperature',mode='add',value=value)])
                for title,value in [('温暖',.35),('冷淡',-.30)]])
        def preview(self,key,params,quality=None):
            return dict(preview=str(self.asset(key).image_path),render_ms=1,cache_hit=False,inference_count=0,dehaze_amt=0)
        service.Engine.batch_tone_overview=overview
        service.Engine.batch_tone_check=fit
        service.Engine.preview=preview
        assistant.AssistantBridge._invoke=invoke
        service.serve(sys.argv[sys.argv.index('--root')+1],os.environ['PHOTO_EDIT_SESSION_TOKEN'])
        """
        try script.write(to: engineFolder.appendingPathComponent("service.py"), atomically: true, encoding: .utf8)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGO0qdjCgA0wYRUdtBIAHQ8BeIKmlrAAAAAASUVORK5CYII="))
        let files = ["street", "portrait", "second", "missing", "excluded"].map { fixture.appendingPathComponent($0 + ".png") }
        for url in files { try png.write(to: url) }
        let store = WorkspaceStore(engine: EngineClient(root: fixture))
        store.libraryDirectory = fixture.appendingPathComponent("catalog")
        let provider = store.assistantProvider, consent = store.visionConsents
        defer { store.assistantProvider = provider; store.visionConsents = consent }
        store.providers = [AssistantProvider(id: "claude", title: "Claude Code", available: true)]
        store.assistantProvider = "claude"
        store.visionConsents.insert("claude")
        let imported: ImportResponse = try await store.engine.request("import", body: ["paths": files.map(\.path)])
        store.photos = imported.photos.map { photo in
            var record = PhotoRecord(imported: photo, assetID: photo.id)
            record.ready = true
            return record
        }
        try #require(store.photos.count == files.count)
        store.currentID = store.photos[0].id
        store.selectedIDs = [store.photos[0].id]
        store.photos[1].parameters.exposure = 0.25
        store.photos[3].isMissing = true
        store.photos[4].excluded = true
        store.references = [imported.photos[0]]
        let before = store.photos.map(\.snapshot)
        store.chatDraft = "整场统一一下"
        store.sendChat()
        await store.batchToneOverviewTask?.value
        let choice = try #require(store.chatMessages.last)
        #expect(choice.batchTone?.representatives.first?.id == store.photos[1].id)
        #expect(choice.batchTone?.overview?.scenes == ["portrait": 2, "landscape": 1])

        store.chooseBatchToneSample(messageID: choice.id, makeNew: true)
        await store.assistantTask?.value
        let result = try #require(store.chatMessages.last)
        #expect(result.variants.count == 2)
        #expect(result.sampleBatchScope == .album)
        #expect(store.photos.map(\.snapshot) == before)
        let first = try #require(result.variants.first)
        store.applyVariant(first, checkBatch: true)
        await store.assistantTask?.value
        let proposal = try #require(store.chatMessages.last?.batchTone)
        #expect(proposal.sourcePhotoID == store.photos[1].id && proposal.fitIDs == [store.photos[2].id])
        #expect(proposal.mismatchItems.map(\.id) == [store.photos[0].id])
        #expect(store.photos[1].parameters.temperature == 0.35 && store.photos[1].parameters.exposure == 0.25)
        #expect(store.photos[0].snapshot == before[0] && store.photos[2...4].map(\.snapshot) == Array(before[2...4]))
        store.previewTask?.cancel()
    }

    @Test(arguments: [false, true])
    func selectionAndFailureRetryKeepEachPhotosLocalEdits(withInterveningEdit: Bool) async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("tmp/batch-tone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fixture) }
        let engineDir = fixture.appendingPathComponent("engine")
        try FileManager.default.createDirectory(at: engineDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = .withoutEscapingSlashes
        let pythonPath = String(decoding: try encoder.encode(root.appendingPathComponent("engine").path), as: UTF8.self)
        let seen = fixture.appendingPathComponent("calls.json")
        let outputPath = String(decoding: try encoder.encode(seen.path), as: UTF8.self)
        let script = """
        import json, os, sys
        sys.path.insert(0, \(pythonPath))
        import service
        calls={'scope':[], 'matches':[]}
        def fit(self, source, ids):
            calls['scope']=[self.asset(key).path.stem for key in ids]
            return {'results':[{'id':key,'fit':True,'reason':''} for key in ids]}
        def match(self, source, items, allow_partial=False):
            assert allow_partial
            calls['matches'].append([self.asset(item['id']).path.stem for item in items])
            with open(\(outputPath), 'w') as output: json.dump(calls,output)
            results,failed=[],[]
            for item in items:
                key=item['id']; name=self.asset(key).path.stem
                if name=='exposure' and len(calls['matches'])==1:
                    failed.append({'id':key,'error':'模拟曝光失败'})
                else: results.append({'id':key,'exposure':-.25})
            return {'results':results,'failed':failed}
        def preview(self,key,params,quality=None):
            asset=self.asset(key)
            if asset.path.stem=='preview' and params.get('temperature')==.45 and len(calls['matches'])==1:
                raise ValueError('模拟预览失败')
            return dict(preview=str(asset.image_path),render_ms=1,cache_hit=False,inference_count=0,dehaze_amt=0)
        service.Engine.batch_tone_check=fit
        service.Engine.match_exposure=match
        service.Engine.preview=preview
        service.serve(sys.argv[sys.argv.index('--root')+1],os.environ['PHOTO_EDIT_SESSION_TOKEN'])
        """
        try script.write(to: engineDir.appendingPathComponent("service.py"), atomically: true, encoding: .utf8)
        let image = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGO0qdjCgA0wYRUdtBIAHQ8BeIKmlrAAAAAASUVORK5CYII="))
        let photos = ["sample", "good", "exposure", "preview", "manual", "outside", "excluded", "missing"]
        let paths = photos.map { fixture.appendingPathComponent($0 + ".png") }
        for path in paths { try image.write(to: path) }
        let store = WorkspaceStore(engine: EngineClient(root: fixture))
        store.libraryDirectory = fixture.appendingPathComponent("catalog")
        let imported: ImportResponse = try await store.engine.request("import", body: ["paths": paths.map(\.path)])
        try #require(imported.photos.count == photos.count)
        store.photos = imported.photos.map { photo in
            var record = PhotoRecord(imported: photo, assetID: photo.id)
            record.ready = true
            return record
        }
        store.adoptImportedPhotos(intoNewAlbum: true, title: "批量重试", source: fixture.path)
        store.currentID = store.photos[0].id
        store.selectedIDs = Set(store.photos.enumerated().filter { $0.offset != 5 }.map { $0.element.id })
        store.photos[0].parameters.temperature = 0.45
        store.photos[1].parameters.crop = [0.1, 0.1, 0.7, 0.7]
        var sky = LocalAdjustment()
        sky.exposure = -0.2
        store.photos[1].parameters.local = ["sky": sky]
        store.photos[4].parameters.temperature = -0.15
        store.photos[6].excluded = true
        store.photos[7].isMissing = true
        let base = store.photos.map(\.snapshot)

        store.chatDraft = "整场统一一下"; store.sendChat()
        #expect(store.chatMessages.last?.batchTone?.state == "chooseSample")
        #expect(store.photos.map(\.snapshot) == base)
        store.chatDraft = "把样张色调套到我选的照片"; store.sendChat()
        await store.assistantTask?.value
        let proposal = try #require(store.chatMessages.last)
        let card = try #require(proposal.batchTone)
        #expect(card.scope == .selection)
        #expect(card.fitIDs == Array(store.photos[1...3].map(\.id)))
        #expect(card.mismatchItems.map(\.id) == [store.photos[4].id])
        #expect(proposal.text.contains("1 张原图缺失"))

        store.executeBatchToneSync(messageID: proposal.id)
        await store.assistantTask?.value
        let first = try #require(store.chatMessages.last?.batchTone)
        #expect(first.appliedCount == 2 && first.exposureMatchedCount == 1)
        #expect(first.issues.map(\.id).sorted() == store.photos[2...3].map(\.id).sorted())
        #expect(store.photos[1].parameters.crop == base[1].parameters.crop)
        #expect(store.photos[1].parameters.local == base[1].parameters.local)
        #expect(store.photos[1].ready && store.photos[1].previewPath != nil)
        #expect(store.photos[2].parameters.temperature == 0.45 && store.photos[2].parameters.exposure == 0)
        #expect(store.photos[3...7].map(\.snapshot) == Array(base[3...7]))
        let firstSuccess = store.photos[1].snapshot
        let initialChangeID = store.chatMessages.last?.changeID
        let initialStepID = store.albumSteps.last?.id
        if withInterveningEdit {
            let separate = store.photos[5]
            store.photos[5].parameters.exposure = 0.32
            store.recordChange("另调一张", before: [separate.id: separate.snapshot])
        }
        let beforeRetry = store.photos.map(\.snapshot)

        store.executeBatchToneSync(messageID: proposal.id, retry: true)
        await store.assistantTask?.value
        let final = try #require(store.chatMessages.last?.batchTone)
        #expect(final.appliedCount == 3 && final.exposureMatchedCount == 3 && final.issues.isEmpty)
        #expect(store.photos[1].snapshot == firstSuccess && store.photos[2].parameters.exposure == -0.25)
        #expect(store.photos[3].parameters.temperature == 0.45 && store.photos[3].previewPath != nil)
        #expect(store.photos[4...7].map(\.snapshot) == Array(beforeRetry[4...7]))
        let afterRetry = store.photos.map(\.snapshot)
        struct Calls: Decodable { let scope: [String]; let matches: [[String]] }
        let calls = try JSONDecoder().decode(Calls.self, from: Data(contentsOf: seen))
        #expect(calls.scope == ["good", "exposure", "preview", "manual"])
        #expect(calls.matches.first == ["good", "exposure", "preview"])
        #expect(Set(calls.matches.last ?? []) == ["exposure", "preview"])
        if withInterveningEdit {
            #expect(store.albumSteps.count == 3)
            store.undo(); store.previewTask?.cancel()
            #expect(store.photos.map(\.snapshot) == beforeRetry)
            #expect(store.chatMessages.last?.batchTone?.appliedCount == 2)
            #expect(store.chatMessages.last?.batchTone?.issues.count == 2)
            #expect(store.chatMessages.last?.changeID == initialChangeID && store.chatMessages.last?.wasUndone == false)
            store.undo(); store.previewTask?.cancel()
            #expect(store.photos[5].snapshot == base[5])
        } else {
            #expect(store.undoChanges.count == 1 && store.albumSteps.count == 1)
            #expect(store.chatMessages.last?.changeID == initialChangeID && store.albumSteps.last?.id == initialStepID)
            #expect(store.albumSteps.last?.states.count == 3)
        }
        store.undo(); store.previewTask?.cancel()
        #expect(store.photos.map(\.snapshot) == base)
        #expect(store.chatMessages.last?.wasUndone == true)
        let redoCount = withInterveningEdit ? 3 : 1
        for _ in 0..<redoCount { store.redo(); store.previewTask?.cancel() }
        #expect(store.photos.map(\.snapshot) == afterRetry)
        #expect(store.chatMessages.last?.wasUndone == false && store.chatMessages.last?.batchTone?.appliedCount == 3)
    }
}
