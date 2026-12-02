import Foundation

enum HSLMixChannel: String, CaseIterable, Identifiable {
    case hue = "h", saturation = "s", lightness = "l"
    var id: Self { self }
    var title: String {
        switch self {
        case .hue: "色相"
        case .saturation: "饱和度"
        case .lightness: "明亮度"
        }
    }
}

extension AdjustmentParameters {
    mutating func setMix(_ value: Double, band: String, channel: HSLMixChannel) {
        var values = hsl[band] ?? [:]
        values[channel.rawValue] = value == 0 ? nil : value
        hsl[band] = values.isEmpty ? nil : values
    }
}

struct TargetedMixDrag {
    let id = UUID()
    let photoID: String
    let assetID: String
    let channel: HSLMixChannel
    var band: String?
    var initialValue = 0.0
    var vertical = 0.0
    var ended = false
    var editing = false
}

extension WorkspaceStore {
    private static let mixBandNames = [
        "red": "红色", "orange": "橙色", "yellow": "黄色", "green": "绿色",
        "aqua": "青绿", "blue": "蓝色", "purple": "紫色", "magenta": "洋红"
    ]

    func startTargetedMix(_ channel: HSLMixChannel) {
        stopTargetedMix()
        guard current?.isMissing == false, !controlsBlocked, !grid else { return }
        stopSharpDetail()
        selectLocalRegion(nil)
        showOriginal = false
        splitCompare = false
        targetedMixChannel = channel
        targetedMixHint = "在照片上按住颜色，上下拖动"
    }

    func stopTargetedMix() {
        clearTargetedMixDrag()
        targetedMixChannel = nil
        targetedMixHint = ""
    }

    private func clearTargetedMixDrag() {
        targetedMixTask?.cancel()
        targetedMixTask = nil
        if targetedMixDrag?.editing == true { finishEditing() }
        targetedMixDrag = nil
    }

    func beginTargetedMix(x: Double, y: Double) {
        clearTargetedMixDrag()
        guard let photo = current, let channel = targetedMixChannel, !controlsBlocked,
              (0...1).contains(x), (0...1).contains(y) else { return }
        finishEditing()
        let drag = TargetedMixDrag(photoID: photo.id, assetID: photo.assetID, channel: channel)
        targetedMixDrag = drag
        targetedMixHint = "正在取色…"
        targetedMixTask = Task {
            struct Sample: Decodable { var band: String? }
            do {
                let sample: Sample = try await engine.request("sample-hsl", body: [
                    "id": photo.assetID, "params": try EngineClient.object(photo.parameters),
                    "quality": try EngineClient.object(photo.quality), "x": x, "y": y
                ])
                guard !Task.isCancelled, targetedMixDrag?.id == drag.id else { return }
                targetedMixTask = nil
                guard current?.snapshot == photo.snapshot, targetedMixChannel == channel, !controlsBlocked else {
                    clearTargetedMixDrag()
                    targetedMixHint = "照片已变化，可以重新取色"
                    return
                }
                guard let band = sample.band, let name = Self.mixBandNames[band] else {
                    targetedMixHint = "这里颜色不明显，试试附近的彩色区域"
                    clearTargetedMixDrag()
                    return
                }
                targetedMixDrag?.band = band
                targetedMixDrag?.initialValue = photo.parameters.hsl[band]?[channel.rawValue] ?? 0
                targetedMixHint = name + channel.title
                applyTargetedMix()
            } catch {
                guard !Task.isCancelled, targetedMixDrag?.id == drag.id else { return }
                clearTargetedMixDrag()
                targetedMixHint = "这次取色未完成，请再试一次"
            }
        }
    }

    func moveTargetedMix(vertical: Double, ended: Bool = false) {
        guard targetedMixDrag != nil else { return }
        targetedMixDrag?.vertical = vertical
        targetedMixDrag?.ended = ended
        applyTargetedMix()
    }

    private func applyTargetedMix() {
        guard let drag = targetedMixDrag, let band = drag.band, let name = Self.mixBandNames[band],
              current?.id == drag.photoID, current?.assetID == drag.assetID,
              targetedMixChannel == drag.channel, !controlsBlocked else { return }
        if abs(drag.vertical) >= 4 || drag.editing {
            let label = name + drag.channel.title
            let value = min(1, max(-1, drag.initialValue - drag.vertical / 160))
            if !drag.editing {
                beginEditing(label)
                targetedMixDrag?.editing = true
            }
            update { $0.setMix(value, band: band, channel: drag.channel) }
            targetedMixHint = drag.ended ? label : label + String(format: " %+.0f", value * 100)
        }
        if drag.ended { clearTargetedMixDrag() }
    }
}
