import AppKit
import Testing
@testable import PhotoEdit

@MainActor @Suite struct MarkThumbnailTests {
    @Test func previewShowsMarkerAtItsActualLocation() throws {
        let image = NSImage(size: NSSize(width: 400, height: 300))
        image.lockFocus()
        NSColor.darkGray.setFill()
        NSRect(x: 0, y: 0, width: 400, height: 300).fill()
        image.unlockFocus()
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("mark-test-\(UUID()).png")
        try data.write(to: source)
        let path = try #require(MarkThumbnail.preview(photoPath: source.path, box: [0.4, 0.3, 0.6, 0.7], number: 1, isPoint: false))
        let preview = try #require(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: path))))
        var leftEdge = 0, rightEdge = 0
        for y in 0..<preview.pixelsHigh {
            for x in 0..<preview.pixelsWide {
                guard let color = preview.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent - color.redComponent > 0.2 && color.greenComponent - color.redComponent > 0.15 {
                    if abs(Double(x) / Double(preview.pixelsWide) - 0.28) < 0.03 { leftEdge += 1 }
                    if abs(Double(x) / Double(preview.pixelsWide) - 0.72) < 0.03 { rightEdge += 1 }
                }
            }
        }
        #expect(leftEdge > 0 && rightEdge > 0)

        let overviewPath = try #require(MarkThumbnail.overview(photoPath: source.path, box: [0.4, 0.3, 0.6, 0.7], number: 1, isPoint: false))
        let card = MentionPreviewCard(frame: NSRect(x: 0, y: 0, width: 300, height: 220))
        card.overview = try #require(NSImage(contentsOfFile: overviewPath))
        card.image = try #require(NSImage(contentsOfFile: path))
        card.zoomBox = MarkThumbnail.zoomBounds([0.4, 0.3, 0.6, 0.7], isPoint: false)
        for (name, elapsed) in [("start", 0.0), ("middle", 0.225)] {
            card.appearAt = ProcessInfo.processInfo.systemUptime - elapsed
            let snapshot = try #require(card.bitmapImageRepForCachingDisplay(in: card.bounds))
            card.cacheDisplay(in: card.bounds, to: snapshot)
            let data = try #require(snapshot.representation(using: .png, properties: [:]))
            try data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("suitone-zoom-\(name).png"))
        }
        card.appearAt = ProcessInfo.processInfo.systemUptime - 1
        let rendered = try #require(card.bitmapImageRepForCachingDisplay(in: card.bounds))
        card.cacheDisplay(in: card.bounds, to: rendered)
        let frame = try #require(rendered.representation(using: .png, properties: [:]))
        try frame.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("suitone-zoom-final.png"))
        var visibleMarker = false
        for y in 0..<rendered.pixelsHigh where !visibleMarker {
            for x in 0..<rendered.pixelsWide {
                guard let color = rendered.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent - color.redComponent > 0.2 && color.greenComponent - color.redComponent > 0.15 {
                    visibleMarker = true
                    break
                }
            }
        }
        #expect(visibleMarker)
        for x in 0..<rendered.pixelsWide {
            for y in [0, rendered.pixelsHigh - 1] {
                guard let color = rendered.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                #expect(!(color.blueComponent - color.redComponent > 0.2 && color.greenComponent - color.redComponent > 0.15), "标记不能贴着预览边缘被截断")
            }
        }
    }
}
