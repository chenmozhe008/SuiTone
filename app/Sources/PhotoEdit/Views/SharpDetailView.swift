import SwiftUI
import ImageIO

/// 与引擎的 geometry.apply 和 detail_box 共享同一个坐标约定：
/// 先计算最终出片尺寸，再用归一化定位点截取整数像素，靠边时整块内移。
enum SharpDetailGeometry {
    static func outputSize(_ source: CGSize, applying edit: GeometryAdjustment) -> CGSize {
        var w = max(1, source.width), h = max(1, source.height)
        if abs(edit.rotation.truncatingRemainder(dividingBy: 180)) == 90 { swap(&w, &h) }
        if abs(edit.angle) >= 0.01, edit.angle.isFinite {
            let angle = CGFloat(edit.angle) * .pi / 180
            let c = abs(cos(angle)), s = abs(sin(angle))
            if edit.rotationExpanded == true {
                let width = w * c + h * s, height = w * s + h * c
                w = ceil((w + width) / 2) - floor((w - width) / 2)
                h = ceil((h + height) / 2) - floor((h - height) / 2)
            } else {
                let scale = c + s * max(w / h, h / w)
                w = max(1, floor(w / scale) - 1)
                h = max(1, floor(h / scale) - 1)
            }
        }
        if let crop = edit.crop, crop.count == 4, crop.allSatisfy(\.isFinite) {
            let x = max(0, (crop[0] * w).rounded(.toNearestOrEven))
            let y = max(0, (crop[1] * h).rounded(.toNearestOrEven))
            let width = min(w, ((crop[0] + crop[2]) * w).rounded(.toNearestOrEven)) - x
            let height = min(h, ((crop[1] + crop[3]) * h).rounded(.toNearestOrEven)) - y
            if width >= 8, height >= 8 { w = width; h = height }
        }
        return CGSize(width: w, height: h)
    }

    static func tile(in full: CGSize, point: CGPoint, size: SharpDetailSize) -> CGRect {
        let w = min(full.width, CGFloat(size.width)), h = min(full.height, CGFloat(size.height))
        let x = min(full.width - w, max(0, (point.x * full.width - w / 2).rounded(.toNearestOrEven)))
        let y = min(full.height - h, max(0, (point.y * full.height - h / 2).rounded(.toNearestOrEven)))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// ImportedPhoto 的尺寸是代理图尺寸，并非原片。只读取文件头，绝不解码大图。
    static func baseSize(path: String, operations: [RemovalOperation]) -> CGSize? {
        let generated = operations.lastIndex { $0.generated != nil && $0.geometry == nil }
        let sourcePath = generated.flatMap { operations[$0].generated } ?? path
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: sourcePath) as CFURL, options),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        var size = generated == nil && (5...8).contains(orientation)
            ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        for operation in operations.dropFirst((generated ?? -1) + 1) {
            if let geometry = operation.geometry { size = outputSize(size, applying: geometry) }
        }
        return size
    }
}

struct SharpDetailView: View {
    let store: WorkspaceStore
    let photo: PhotoRecord
    let point: CGPoint
    @Environment(\.displayScale) private var displayScale
    @State private var base: (asset: String, size: CGSize)?

    private var path: String {
        if let preview = photo.previewPath, PhotoSize.ratio(preview) != nil { return preview }
        if PhotoSize.ratio(photo.imported.original) != nil { return photo.imported.original }
        return photo.imported.thumbnail
    }

    private var fullSize: CGSize {
        let source = base?.asset == photo.assetID ? base?.size : nil
        let proxy = CGSize(width: max(1, photo.imported.width), height: max(1, photo.imported.height))
        let size = source ?? proxy
        let scale = CGFloat(max(1, photo.quality.scale))
        let p = photo.parameters
        return SharpDetailGeometry.outputSize(CGSize(width: size.width * scale, height: size.height * scale),
            applying: GeometryAdjustment(rotation: p.rotation, angle: p.angle, rotationExpanded: p.rotationExpanded,
                                         flip: p.flip, crop: p.crop))
    }

    var body: some View {
        let current = store.sharpDetailInput
        let frame = store.sharpDetailFrame
        let exact = frame?.input == current ? frame?.image : nil
        let full = fullSize
        let path = self.path
        GeometryReader { geometry in
            let size = store.sharpDetailSize ?? SharpDetailSize(canvas: geometry.size, scale: displayScale)
            let tile = SharpDetailGeometry.tile(in: full, point: point, size: size)
            let rawWidth = (exact.map { CGFloat($0.width) } ?? tile.width) / displayScale
            let rawHeight = (exact.map { CGFloat($0.height) } ?? tile.height) / displayScale
            // 小图 1:1 在 Retina 屏上会缩成带大黑边的一小块；当完整图比画布小时，按原比例适配铺满，不再显得变小。
            let isFullFrame = tile.width >= full.width - 1 && tile.height >= full.height - 1
            let fitsSmaller = isFullFrame && rawWidth < geometry.size.width * 0.94 && rawHeight < geometry.size.height * 0.94
            let fitScale: CGFloat = fitsSmaller
                ? min((geometry.size.width - 48) / max(1, rawWidth), (geometry.size.height - 48) / max(1, rawHeight))
                : 1
            let width = fitsSmaller ? rawWidth * fitScale : rawWidth
            let height = fitsSmaller ? rawHeight * fitScale : rawHeight
            ZStack {
                if let exact {
                    Image(exact, scale: displayScale, label: Text("100% 锐化细节"))
                        .resizable()
                        .interpolation(fitsSmaller ? .high : .none)
                } else {
                    // 立即复用当前画布缓存，按原尺寸定位裁切。代理帧绝不标作 100%。
                    LocalPhoto(path: path, fill: true)
                        .frame(width: (full.width / displayScale) * fitScale,
                               height: (full.height / displayScale) * fitScale)
                        .offset(x: (-tile.minX / displayScale) * fitScale,
                                y: (-tile.minY / displayScale) * fitScale)
                        .frame(width: width, height: height, alignment: .topLeading)
                        .clipped()
                }
            }
            .frame(width: width, height: height)
            .position(x: alignedCenter(width, in: geometry.size.width),
                      y: alignedCenter(height, in: geometry.size.height))
            .transaction { $0.animation = nil }
            .overlay(alignment: .topTrailing) {
                if !isFullFrame {
                    navigator(path: path, full: full, tile: tile).padding(12)
                }
            }
        }
        .clipped()
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 8) {
                if exact != nil {
                    let isFull = (full.width <= CGFloat(store.sharpDetailSize?.width ?? 0) + 1)
                        && (full.height <= CGFloat(store.sharpDetailSize?.height ?? 0) + 1)
                    Text(isFull ? "细节预览（原图已完整显示）· 空格返回" : "1:1 原尺寸细节 · 空格返回")
                } else if store.sharpDetailFailed {
                    Text("原尺寸细节更新失败")
                    Button("重试") { store.refreshSharpDetail() }.buttonStyle(.plain).underline()
                    Button("返回") { store.stopSharpDetail() }.buttonStyle(.plain).underline()
                } else {
                    Text("正在更新原尺寸细节…")
                }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 12).padding(.vertical, 6.5)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Color.black.opacity(0.42), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7))
            .padding(12)
        }
        .task(id: photo.assetID) {
            let id = photo.assetID, source = photo.imported.path, operations = photo.operations
            let size = await Task.detached(priority: .userInitiated) {
                SharpDetailGeometry.baseSize(path: source, operations: operations)
            }.value
            if let size, !Task.isCancelled, store.current?.assetID == id { base = (id, size) }
        }
    }

    private func alignedCenter(_ dimension: CGFloat, in available: CGFloat) -> CGFloat {
        floor((available - dimension) * displayScale / 2) / displayScale + dimension / 2
    }

    private func navigator(path: String, full: CGSize, tile: CGRect) -> some View {
        let factor = min(134 / full.width, 100 / full.height)
        let width = full.width * factor, height = full.height * factor
        return LocalPhoto(path: path).frame(width: width, height: height)
            .overlay {
                Rectangle().strokeBorder(.white, lineWidth: 1.5)
                    .frame(width: tile.width * factor, height: tile.height * factor)
                    .shadow(color: .black, radius: 2)
                    .position(x: tile.midX * factor, y: tile.midY * factor).allowsHitTesting(false)
            }
            .overlay { Rectangle().strokeBorder(.white.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let selected = CGPoint(x: min(1, max(0, drag.location.x / width)),
                                       y: min(1, max(0, drag.location.y / height)))
                if selected != store.sharpDetailPoint { store.sharpDetailPoint = selected }
            })
            .help("点按或拖动定位细节")
            .accessibilityLabel("细节定位")
    }
}
