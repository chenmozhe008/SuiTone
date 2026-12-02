import AppKit
import ImageIO

struct SharpDetailSize: Equatable, Sendable {
    let width: Int
    let height: Int

    init(canvas: CGSize, scale: CGFloat) {
        width = Int(max(1, min(1280, (canvas.width - 24) * scale)))
        height = Int(max(1, min(896, (canvas.height - 24) * scale)))
    }
}

struct SharpDetailInput: Equatable {
    let photoID: String
    let assetID: String
    let parameters: AdjustmentParameters
    let quality: QualitySettings
    let point: CGPoint
    let size: SharpDetailSize
}

extension WorkspaceStore {
    var sharpDetailInput: SharpDetailInput? {
        guard let point = sharpDetailPoint, let size = sharpDetailSize, let photo = current, photo.ready, !photo.isMissing,
              inspectorTab == "adjust", !grid, !showOriginal, !splitCompare else { return nil }
        return SharpDetailInput(photoID: photo.id, assetID: photo.assetID, parameters: photo.parameters,
                                quality: photo.quality, point: point, size: size)
    }

    func startSharpDetail() {
        guard sharpDetailPoint == nil, current?.ready == true, current?.isMissing == false,
              inspectorTab == "adjust", !controlsBlocked else { return }
        stopTargetedMix()
        grid = false; showOriginal = false; splitCompare = false
        sharpDetailPoint = CGPoint(x: 0.5, y: 0.5)
    }

    func stopSharpDetail() {
        sharpDetailPoint = nil
        sharpDetailFrame = nil
        sharpDetailLoading = false
        sharpDetailFailed = false
    }

    func refreshSharpDetail() {
        guard sharpDetailInput != nil else { return }
        sharpDetailLoading = true
        sharpDetailFailed = false
        guard sharpDetailTask == nil else { return }
        sharpDetailTask = Task {
            defer { sharpDetailTask = nil; sharpDetailLoading = false }
            while let input = sharpDetailInput {
                // 只排一次原尺寸请求，途中继续拖动时等当前请求结束再取最新状态。
                try? await Task.sleep(for: .milliseconds(160))
                guard input == sharpDetailInput else { continue }
                do {
                    struct Result: Decodable { let path: String }
                    let result: Result = try await engine.request("sharp-detail", body: [
                        "id": input.assetID, "params": try EngineClient.object(input.parameters),
                        "quality": try EngineClient.object(input.quality), "x": Double(input.point.x), "y": Double(input.point.y),
                        "width": input.size.width, "height": input.size.height
                    ])
                    let url = URL(fileURLWithPath: result.path)
                    defer { try? FileManager.default.removeItem(at: url) }
                    guard input == sharpDetailInput else { continue }
                    let data = try Data(contentsOf: url)
                    let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                    if let source = CGImageSourceCreateWithData(data as CFData, nil),
                       let image = CGImageSourceCreateImageAtIndex(source, 0, options) {
                        sharpDetailFrame = image
                    } else {
                        sharpDetailFailed = true
                    }
                } catch {
                    guard input == sharpDetailInput else { continue }
                    sharpDetailFailed = true
                }
                return
            }
        }
    }
}
