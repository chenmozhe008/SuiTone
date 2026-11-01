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

    /// - Parameters:
    ///   - photoPath: 当前照片的预览图（已经是裁切旋转之后的样子）
    ///   - box: 归一化框 [x0, y0, x1, y1]
    ///   - minSide: 框太小时（点标记就是一小片），把裁剪区外扩到画面的这个比例
    private static func crop(photoPath: String, box: [Double], minSide: Double, maxPixel: Int, tag: String) -> String? {
        guard box.count == 4, box[2] > box[0], box[3] > box[1] else { return nil }
        let key = "\(tag)|\(photoPath)|" + box.map { String(format: "%.3f", $0) }.joined(separator: ",")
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
        CGImageDestinationAddImage(dest, cropped, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        cache[key] = url.path
        return url.path
    }

    /// 输入框小方格用的裁剪：外扩到画面 1/5，保证方块里看得出是哪儿。
    static func path(photoPath: String, box: [Double]) -> String? {
        crop(photoPath: photoPath, box: expanded(box, fraction: 0.2), minSide: 0.2, maxPixel: 640, tag: "chip")
    }

    /// 点开浮窗的特写：外扩到画面近一半，长边 640 像素，铺 300pt 卡片足够清晰。
    static func preview(photoPath: String, box: [Double]) -> String? {
        crop(photoPath: photoPath, box: expanded(box, fraction: 0.45), minSide: 0.45, maxPixel: 640, tag: "view")
    }

    /// 浮窗第一步的全景：整张照片，长边 560。
    static func overview(photoPath: String) -> String? {
        crop(photoPath: photoPath, box: [0, 0, 1, 1], minSide: 0, maxPixel: 560, tag: "all")
    }
}
