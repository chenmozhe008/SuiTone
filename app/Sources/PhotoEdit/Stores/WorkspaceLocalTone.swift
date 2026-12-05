import Foundation

enum LocalToneCommand: String, CaseIterable {
    case faceLight = "face_light"
    case skinDeyellow = "skin_deyellow"
    case fadeSkinSpots = "fade_skin_spots"
    case balanceGroupFaces = "balance_group_faces"
    case matchSkinReference
    case darkenSky = "darken_sky"
    case liftShadows = "lift_shadows"

    private static let trailingLimits = Set(allCases.flatMap(\.allowedLimits)).sorted { $0.count > $1.count }

    static func interpret(_ message: String) -> [Self]? {
        let breaks = CharacterSet(charactersIn: "，,。；;！!？?、").union(.newlines)
        let text = message.filter { !$0.isWhitespace || $0.isNewline }
            .replacingOccurrences(of: "再把", with: "，把")
        let parts = text.components(separatedBy: breaks)
        let scopePhrases: Set<String> = ["只动所选照片", "只动我选的"]
        var commands: [Self] = [], limits: Set<String> = []
        var onlyOne = false
        for part in parts where !part.isEmpty && part != "谢谢" && !scopePhrases.contains(part) {
            var phrase = part
            for word in ["然后", "同时", "麻烦你", "麻烦", "请", "帮我", "帮忙", "先"] where phrase.hasPrefix(word) {
                phrase.removeFirst(word.count)
            }
            if phrase.hasSuffix("吧") { phrase.removeLast() }
            var action = phrase
            for word in ["只", "把", "给"] where action.hasPrefix(word) {
                action.removeFirst(word.count)
            }
            let trailingLimit = trailingLimits.first { action.hasSuffix($0) }
            let instruction = trailingLimit.map { String(action.dropLast($0.count)) } ?? action
            if let command = Self.action(for: instruction) {
                commands.append(command)
                if let trailingLimit { limits.insert(trailingLimit) }
                onlyOne = onlyOne || phrase.hasPrefix("只")
            } else {
                limits.insert(phrase)
            }
        }
        guard let first = commands.first else { return nil }
        if commands.count == 1 { return limits.isSubset(of: first.allowedLimits) ? commands : nil }
        guard !onlyOne, commands.count == 2 else { return nil }
        switch Set(commands) {
        case [.faceLight, .darkenSky]:
            // 天空属于背景，组合请求里的“背景不动”需要另行确认。
            return limits.isSubset(of: Self.darkenSky.allowedLimits.subtracting(["只动天空"])) ? commands : nil
        case [.faceLight, .skinDeyellow]:
            return limits.isSubset(of: Self.skinDeyellow.allowedLimits) ? commands : nil
        default:
            return nil
        }
    }

    private static func action(for phrase: String) -> Self? {
        switch phrase {
        case "脸亮一点", "脸再亮一点", "脸提亮一点", "脸稍微亮一点", "脸稍微提亮一点",
             "人脸亮一点", "人脸提亮一点", "人脸稍微提亮一点",
             "脸提亮点", "人脸提亮点", "脸稍微提亮点", "人脸稍微提亮点",
             "人脸补光", "脸补一点光":
            .faceLight
        case "肤色去黄", "肤色去黄一点", "肤色再去一点黄", "肤色的黄气收一点", "肤色黄气收一点",
             "皮肤去黄", "皮肤的黄气收一点", "肤色别那么黄", "肤色稍微去黄一点":
            .skinDeyellow
        case "痘印淡一点", "淡化痘印", "小红点淡一点", "淡化脸上的小红点":
            .fadeSkinSpots
        case "合影里暗的脸提亮一点", "合影里暗的脸亮一点", "合影里偏暗的人脸提亮一点", "合影里暗脸提一点", "合影暗脸均衡":
            .balanceGroupFaces
        case "照参考图调肤色", "照参考图只调肤色", "按参考图调肤色", "参考图只调肤色", "参考图只匹配肤色", "肤色照参考图调", "按参考图统一肤色":
            .matchSkinReference
        case "天空暗一点", "天空再暗一点", "天空压暗一点", "天空稍微压暗一点", "天空压一点":
            .darkenSky
        case "阴影提亮一点", "阴影提一点", "阴影亮一点", "暗部提亮一点":
            .liftShadows
        default:
            nil
        }
    }

    private var allowedLimits: Set<String> {
        switch self {
        case .faceLight: ["背景不动", "背景别动", "背景不要动", "背景保持不变", "别动背景", "保留背景亮度"]
        case .skinDeyellow: Self.faceLight.allowedLimits.union(["保留皮肤纹理", "保留毛孔", "其他不动"])
        case .fadeSkinSpots: ["保留皮肤纹理", "保留毛孔", "背景不动", "其他不动"]
        case .balanceGroupFaces: ["背景不动", "亮的脸不动", "亮脸别动", "其他不动"]
        case .matchSkinReference: ["背景不动", "背景别动", "别动背景", "其他不动", "保留纹理", "保留毛孔", "明暗不变"]
        case .darkenSky: ["其他不动", "只动天空", "保留建筑灯光的暖色", "建筑灯光不动", "灯光不动", "别动灯光", "灯光别动"]
        case .liftShadows: []
        }
    }
}

extension WorkspaceStore {
    func localToneCommands(for message: String) -> [LocalToneCommand]? {
        guard let commands = LocalToneCommand.interpret(message) else { return nil }
        return importing || commands == [.matchSkinReference] || !assistantReady || !visionEnabled ? commands : nil
    }

    func sendLocalTone(_ commands: [LocalToneCommand], message: String, items: [PhotoRecord]) {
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
            if commands == [.matchSkinReference] {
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
                    let quality = try EngineClient.object(photo.quality)
                    var parameters = photo.parameters, notes: [String] = []
                    for command in commands {
                        guard !Task.isCancelled, !assistantCancellationRequested, currentAlbumID == album else { break }
                        let result: Result = try await engine.request("local-tone", body: [
                            "id": photo.assetID, "command": command.rawValue,
                            "params": try EngineClient.object(parameters), "quality": quality
                        ])
                        parameters = result.params; notes += result.notes
                    }
                    changes.append(AssistantChange(id: photo.assetID, params: parameters, notes: notes))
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
