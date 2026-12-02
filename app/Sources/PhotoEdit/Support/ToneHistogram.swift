import CoreGraphics
import Foundation
import ImageIO

struct ToneHistogram: Sendable {
    static let binCount = 64
    let luma: [Int]
    let red: [Int]
    let green: [Int]
    let blue: [Int]

    private static let linear = (0...255).map { level -> Double in
        let value = Double(level) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func load(_ path: String) -> ToneHistogram? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256
              ] as CFDictionary),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var luma = [Int](repeating: 0, count: binCount), red = luma, green = luma, blue = luma
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
            red[r * binCount / 256] += 1
            green[g * binCount / 256] += 1
            blue[b * binCount / 256] += 1
            // 明暗曲线使用 Lab 的 L*，和显示在同一横轴上的分布保持一致。
            let y = 0.2126 * linear[r] + 0.7152 * linear[g] + 0.0722 * linear[b]
            let lightness = y > 216.0 / 24389 ? 116 * cbrt(y) - 16 : (24389.0 / 27) * y
            luma[min(binCount - 1, Int(lightness * Double(binCount) / 100))] += 1
        }
        return ToneHistogram(luma: luma, red: red, green: green, blue: blue)
    }
}
