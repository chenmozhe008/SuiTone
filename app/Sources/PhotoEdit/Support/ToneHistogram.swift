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

    /// 256 级平滑直方图（Lightroom/PS 质感）：3 点平滑 + 99 分位归一化，避免纯黑/纯白单柱把整条曲线压扁。
    struct Smooth256: Sendable {
        let luma: [Double]
        let red: [Double]
        let green: [Double]
        let blue: [Double]
    }

    static func loadSmooth256(_ path: String) -> Smooth256? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 384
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
        var l = [Double](repeating: 0, count: 256)
        var r = l, g = l, b = l
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let rv = Int(pixels[i]), gv = Int(pixels[i + 1]), bv = Int(pixels[i + 2])
            r[rv] += 1
            g[gv] += 1
            b[bv] += 1
            let lum = min(255, max(0, Int((0.2126 * Double(rv) + 0.7152 * Double(gv) + 0.0722 * Double(bv)).rounded())))
            l[lum] += 1
        }
        func smooth(_ arr: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: 256)
            for i in 0..<256 {
                let prev = arr[max(0, i - 1)]
                let cur = arr[i]
                let next = arr[min(255, i + 1)]
                out[i] = (prev + cur * 2 + next) * 0.25
            }
            return out
        }
        let sl = smooth(smooth(l)), sr = smooth(smooth(r)), sg = smooth(smooth(g)), sb = smooth(smooth(b))
        // 用内部区间（3...252）的 98 分位作为基准高度，防止纯黑/纯白尖峰把中间调压成一条线。
        let interior = (Array(sr[3..<253]) + Array(sg[3..<253]) + Array(sb[3..<253])).sorted()
        let refPeak = max(1.0, interior.isEmpty ? 1.0 : interior[min(interior.count - 1, Int(Double(interior.count) * 0.985))] * 1.18)
        let lumaInterior = Array(sl[3..<253]).sorted()
        let lumaPeak = max(1.0, lumaInterior.isEmpty ? 1.0 : lumaInterior[min(lumaInterior.count - 1, Int(Double(lumaInterior.count) * 0.985))] * 1.18)
        func norm(_ v: Double, peak: Double) -> Double {
            let ratio = min(1.0, max(0.0, v / peak))
            // 轻度伽马动态压缩：避免暗调照片一侧顶穿、另一侧死平，呈 Lightroom 舒展曲线。
            return pow(ratio, 0.56)
        }
        return Smooth256(
            luma: sl.map { norm($0, peak: lumaPeak) },
            red: sr.map { norm($0, peak: refPeak) },
            green: sg.map { norm($0, peak: refPeak) },
            blue: sb.map { norm($0, peak: refPeak) }
        )
    }
}
