import Foundation

enum LocalToneCommand: String {
    case faceLight = "face_light"
    case fadeSkinSpots = "fade_skin_spots"
    case balanceGroupFaces = "balance_group_faces"
    case matchSkinReference
    case darkenSky = "darken_sky"
    case liftShadows = "lift_shadows"

    static func interpret(_ message: String) -> Self? {
        let text = message.filter { !$0.isWhitespace }
        let parts = text.components(separatedBy: CharacterSet(charactersIn: "，,。；;！!"))
            .filter { !$0.isEmpty && $0 != "谢谢" }
        guard var phrase = parts.first else { return nil }
        for word in ["麻烦你", "麻烦", "请", "帮我", "帮忙", "只", "把", "给"] where phrase.hasPrefix(word) {
            phrase.removeFirst(word.count)
        }
        if phrase.hasSuffix("吧") { phrase.removeLast() }
        let limits = Set(parts.dropFirst()).subtracting(["只动所选照片", "只动我选的"])
        switch phrase {
        case "脸亮一点", "脸再亮一点", "脸提亮一点", "人脸亮一点", "人脸提亮一点", "人脸补光", "脸补一点光":
            return limits.isSubset(of: ["背景不动", "背景别动", "背景不要动", "背景保持不变", "别动背景", "保留背景亮度"])
                ? .faceLight : nil
        case "痘印淡一点", "淡化痘印", "小红点淡一点", "淡化脸上的小红点":
            return limits.isSubset(of: ["保留皮肤纹理", "保留毛孔", "背景不动", "其他不动"]) ? .fadeSkinSpots : nil
        case "合影里暗的脸提亮一点", "合影里暗的脸亮一点", "合影里偏暗的人脸提亮一点", "合影里暗脸提一点", "合影暗脸均衡":
            return limits.isSubset(of: ["背景不动", "亮的脸不动", "亮脸别动", "其他不动"]) ? .balanceGroupFaces : nil
        case "照参考图调肤色", "照参考图只调肤色", "按参考图调肤色", "参考图只调肤色", "参考图只匹配肤色", "肤色照参考图调", "按参考图统一肤色":
            return limits.isSubset(of: ["背景不动", "背景别动", "别动背景", "其他不动", "保留纹理", "保留毛孔", "明暗不变"])
                ? .matchSkinReference : nil
        case "天空暗一点", "天空再暗一点", "天空压暗一点", "天空压一点":
            return limits.isSubset(of: ["其他不动", "只动天空", "保留建筑灯光的暖色", "建筑灯光不动", "灯光不动", "别动灯光"])
                ? .darkenSky : nil
        case "阴影提亮一点", "阴影提一点", "阴影亮一点", "暗部提亮一点":
            return limits.isEmpty ? .liftShadows : nil
        default:
            return nil
        }
    }
}

extension WorkspaceStore {
    func localToneCommand(for message: String) -> LocalToneCommand? {
        guard let command = LocalToneCommand.interpret(message) else { return nil }
        return command == .matchSkinReference || !assistantReady || !visionEnabled ? command : nil
    }

    func sendLocalTone(_ command: LocalToneCommand, message: String, items: [PhotoRecord]) {
        finishEditing()
        let album = currentAlbumID
        let referenceIDs = references.map(\.id), scopes = referenceScopes
        chatMessages.append(ChatMessage(role: "user", text: message))
        chatting = true; assistantApplying = true; assistantCancellationRequested = false
        assistantPhase = "正在本机调整"
        syncAlbum()
        assistantTask = Task {
            defer { chatting = false; assistantApplying = false; assistantTask = nil; assistantPhase = "" }
            guard currentAlbumID == album else { return }
            if command == .matchSkinReference {
                let changes = items.map { photo in
                    AssistantChange(id: photo.assetID, params: photo.parameters, notes: [],
                        operations: [AssistantOperation(kind: "match", value: 0)])
                }
                let result = AssistantJob(state: "done", reply: nil, selection: nil, changes: changes, error: nil)
                await applyAssistantResult(result, items: items, referenceIDs: referenceIDs, scopes: scopes,
                                           only: "skin", localTone: true)
                if currentAlbumID == album { syncAlbum() }
                return
            }
            var changes: [AssistantChange] = []
            for (offset, photo) in items.enumerated() {
                guard !Task.isCancelled, !assistantCancellationRequested, currentAlbumID == album else { break }
                assistantPhase = "本机处理 \(offset + 1)/\(items.count) · \(photo.imported.name)"
                do {
                    struct Result: Decodable { let params: AdjustmentParameters; let notes: [String] }
                    let result: Result = try await engine.request("local-tone", body: [
                        "id": photo.assetID, "command": command.rawValue,
                        "params": try EngineClient.object(photo.parameters), "quality": try EngineClient.object(photo.quality)
                    ])
                    changes.append(AssistantChange(id: photo.assetID, params: result.params, notes: result.notes))
                } catch {
                    changes.append(AssistantChange(id: photo.assetID, params: photo.parameters,
                        notes: ["本机调整未完成：" + error.localizedDescription]))
                }
            }
            guard currentAlbumID == album else { return }
            if Task.isCancelled || assistantCancellationRequested {
                chatMessages.append(ChatMessage(role: "assistant", text: "已取消，本次照片保持原样。"))
            } else {
                let result = AssistantJob(state: "done", reply: nil, selection: nil, changes: changes, error: nil)
                await applyAssistantResult(result, items: items, localTone: true)
            }
            syncAlbum()
        }
    }
}
