import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotoEdit

struct ToneHistogramTests {
    @Test func binsFollowRGBAndLabLightness() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let pixels = Data([
            0, 0, 0, 255, 255, 0, 0, 255,
            0, 255, 0, 255, 255, 255, 255, 255,
        ])
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: pixels as CFData))
        let image = try #require(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        let histogram = try #require(ToneHistogram.load(url.path))
        #expect(histogram.red.first == 2 && histogram.red.last == 2)
        #expect(histogram.green.first == 2 && histogram.green.last == 2)
        #expect(histogram.blue.first == 3 && histogram.blue.last == 1)
        #expect(histogram.luma[0] == 1 && histogram.luma[34] == 1)
        #expect(histogram.luma[56] == 1 && histogram.luma[63] == 1)
        #expect(histogram.luma.reduce(0,+) == 4)
    }
}
