import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 标记块的图：从当前照片里裁出标过的那一块。
///
/// 两张图分开出：
/// - `path` 是输入框里 16pt 小方格用的裁剪（小，够看清颜色和轮廓就行）；
/// - `preview` 是点开浮窗用的特写（标记周围一大圈，铺 300pt 卡片不糊）；
/// - `overview` 是浮窗第一步的全景（整张照片先亮相，再放大到特写）。
/// 裁剪结果按「用途 + 照片 + 框」缓存，挪动标记才会重算。
enum MarkThumbnail {
    private static var cache: [String: String] = [:]

    /// 把框外扩到至少画面 `fraction` 的宽高，并夹回画面里。
    private static func expanded(_ box: [Double], fraction: Double) -> [Double] {
        var out = box
        let w = max(0.001, box[2] - box[0]), h = max(0.001, box[3] - box[1])
        if w < fraction {
            let grow = (fraction - w) / 2
            out[0] = max(0, out[0] - grow); out[2] = min(1, out[2] + grow)
        }
        if h < fraction {
            let grow = (fraction - h) / 2
            out[1] = max(0, out[1] - grow); out[3] = min(1, out[3] + grow)
        }
        return out
    }

    static func zoomBounds(_ box: [Double], isPoint: Bool) -> [Double] { expanded(box, fraction: isPoint ? 0.32 : 0.6) }

    /// - Parameters:
    ///   - photoPath: 当前照片的预览图（已经是裁切旋转之后的样子）
    ///   - box: 归一化框 [x0, y0, x1, y1]
    ///   - minSide: 框太小时（点标记就是一小片），把裁剪区外扩到画面的这个比例
    private static func crop(photoPath: String, box: [Double], minSide: Double, maxPixel: Int, tag: String,
                             markerBox: [Double]? = nil, number: Int? = nil, isPoint: Bool = false) -> String? {
        guard box.count == 4, box[2] > box[0], box[3] > box[1] else { return nil }
        let key = "\(tag)|\(photoPath)|\(number ?? 0)|\(isPoint)|" + box.map { String(format: "%.3f", $0) }.joined(separator: ",")
            + "|" + (markerBox ?? []).map { String(format: "%.3f", $0) }.joined(separator: ",")
        if let cached = cache[key], FileManager.default.fileExists(atPath: cached) { return cached }

        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: photoPath) as CFURL, nil),
              let full = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
              ] as CFDictionary) else { return nil }

        let width = CGFloat(full.width), height = CGFloat(full.height)
        // CGImage 的裁剪矩形以左上角为原点，和框的归一化坐标一致。
        var rect = CGRect(x: box[0] * width, y: box[1] * height,
                          width: (box[2] - box[0]) * width, height: (box[3] - box[1]) * height).integral
        // 框太小（比如点选的一处）就往外扩一圈，预览时能看清周围。
        let limit = min(width, height) * CGFloat(minSide)
        if rect.width < limit || rect.height < limit {
            rect = rect.insetBy(dx: max(0, (limit - rect.width) / 2), dy: max(0, (limit - rect.height) / 2))
        }
        rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        guard rect.width >= 8, rect.height >= 8, let cropped = full.cropping(to: rect) else { return nil }

        let name = "mark-\(tag)-" + String(UInt64(bitPattern: Int64(key.hashValue)) & 0xffffffff, radix: 16)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let result = markerBox.flatMap { mark in
            number.flatMap { overlayMarker(on: cropped, crop: rect, fullSize: CGSize(width: width, height: height), box: mark, number: $0, isPoint: isPoint) }
        } ?? cropped
        CGImageDestinationAddImage(dest, result, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        cache[key] = url.path
        return url.path
    }

    /// 在局部预览上保留原标记位置和序号，坐标以裁剪前的整图为准。
    private static func overlayMarker(on image: CGImage, crop: CGRect, fullSize: CGSize,
                                      box: [Double], number: Int, isPoint: Bool) -> CGImage? {
        guard box.count == 4 else { return nil }
        let size = NSSize(width: image.width, height: image.height)
        let rendered = NSImage(size: size)
        rendered.lockFocus()
        NSImage(cgImage: image, size: size).draw(in: NSRect(origin: .zero, size: size))
        let mark = NSRect(x: box[0] * fullSize.width - crop.minX,
                          y: crop.maxY - box[3] * fullSize.height,
                          width: (box[2] - box[0]) * fullSize.width,
                          height: (box[3] - box[1]) * fullSize.height)
        let blue = NSColor(calibratedRed: 0.25, green: 0.75, blue: 1, alpha: 1)
        blue.setStroke()
        let path = isPoint ? NSBezierPath(ovalIn: NSRect(x: mark.midX - 9, y: mark.midY - 9, width: 18, height: 18)) : NSBezierPath(rect: mark)
        path.lineWidth = 2
        path.setLineDash([5, 3], count: 2, phase: 0)
        path.stroke()
        let center = isPoint ? NSPoint(x: mark.midX, y: mark.midY) : NSPoint(x: mark.maxX, y: mark.minY)
        let radius: CGFloat = 10
        let badge = NSRect(x: min(max(0, center.x - radius), max(0, size.width - radius * 2)),
                           y: min(max(0, center.y - radius), max(0, size.height - radius * 2)), width: radius * 2, height: radius * 2)
        blue.setFill(); NSBezierPath(ovalIn: badge).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.black]
        let label = String(number) as NSString
        let labelSize = label.size(withAttributes: attrs)
        label.draw(at: NSPoint(x: badge.midX - labelSize.width / 2, y: badge.midY - labelSize.height / 2), withAttributes: attrs)
        rendered.unlockFocus()
        return rendered.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// 输入框小方格用的裁剪：外扩到画面 1/5，保证方块里看得出是哪儿。
    static func path(photoPath: String, box: [Double]) -> String? {
        crop(photoPath: photoPath, box: expanded(box, fraction: 0.2), minSide: 0.2, maxPixel: 640, tag: "chip")
    }

    /// 点开浮窗的特写：外扩到画面近一半，长边 640 像素，铺 300pt 卡片足够清晰。
    static func preview(photoPath: String, box: [Double], number: Int, isPoint: Bool) -> String? {
        crop(photoPath: photoPath, box: expanded(box, fraction: 0.45), minSide: 0.45, maxPixel: 640, tag: "view",
             markerBox: box, number: number, isPoint: isPoint)
    }

    /// 浮窗第一步的全景：整张照片，长边 560。
    static func overview(photoPath: String, box: [Double], number: Int, isPoint: Bool) -> String? {
        crop(photoPath: photoPath, box: [0, 0, 1, 1], minSide: 0, maxPixel: 560, tag: "all",
             markerBox: box, number: number, isPoint: isPoint)
    }
}
