import AppKit
import SwiftUI
import Testing
@testable import PhotoEdit

@MainActor @Suite struct SharpDetailTests {
    @Test func geometryMatchesEngineBeforeAndAfterExpandedRotation() {
        let size = CGSize(width: 1011, height: 1249)
        var edit = GeometryAdjustment(rotation: 90, angle: 8, flip: "v", crop: [0.12, 0.17, 0.68, 0.59])
        // 与 engine/geometry.py 的原尺寸结果逐个对照。
        #expect(SharpDetailGeometry.outputSize(size, applying: edit) == CGSize(width: 729, height: 512))
        edit.rotationExpanded = true
        #expect(SharpDetailGeometry.outputSize(size, applying: edit) == CGSize(width: 938, height: 693))
        edit = GeometryAdjustment(crop: [0.1, 0.1, 0.001, 0.001])
        #expect(SharpDetailGeometry.outputSize(size, applying: edit) == size)
    }

    @Test func tilePreservesPixelScaleAndClampsAtEdges() {
        let size = SharpDetailSize(canvas: CGSize(width: 324, height: 224), scale: 2)
        #expect(size.width == 600 && size.height == 400)
        let full = CGSize(width: 1601, height: 1203)
        #expect(SharpDetailGeometry.tile(in: full, point: CGPoint(x: 0.5, y: 0.5), size: size)
                == CGRect(x: 500, y: 402, width: 600, height: 400))
        #expect(SharpDetailGeometry.tile(in: full, point: CGPoint(x: 1, y: 0), size: size)
                == CGRect(x: 1001, y: 0, width: 600, height: 400))
        let tiny = CGSize(width: 100, height: 90)
        #expect(SharpDetailGeometry.tile(in: tiny, point: CGPoint(x: 0, y: 1), size: size)
                == CGRect(origin: .zero, size: tiny))
    }

    @Test func zoomReturnsToFitInOneDoubleClickAndClearsPan() {
        let store = WorkspaceStore()
        store.cycleCanvasZoom()
        #expect(store.canvasZoom == min(4, CGFloat(store.doubleClickZoom)))
        store.canvasPan = CGSize(width: 75, height: -21)
        store.cycleCanvasZoom()
        #expect(store.canvasZoom == 1 && store.canvasPan == .zero)
        store.setCanvasZoom(40)
        #expect(store.canvasZoom == 4)
        store.setCanvasZoom(.nan)
        #expect(store.canvasZoom == 4)
        store.sharpDetailPoint = CGPoint(x: 0.5, y: 0.5)
        store.zoomToDetail()
        #expect(store.canvasZoom == 2 && store.sharpDetailPoint == nil)
    }

    @Test func previewRemainsVisibleWhileLoadingAndRejectsObsoleteFrame() throws {
        // 在等待与错误状态实际渲染 SwiftUI 视图；红色旧帧不得覆盖蓝色代理图。
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("proxy.png")
        let bitmap = try #require(CGContext(data: nil, width: 800, height: 600,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(NSColor.blue.cgColor)
        bitmap.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        let blue = try #require(bitmap.makeImage())
        try #require(NSBitmapImageRep(cgImage: blue).representation(using: .png, properties: [:])).write(to: file)
        #expect(SharpDetailGeometry.baseSize(path: file.path, operations: []) == CGSize(width: 800, height: 600))
        let imported = ImportedPhoto(id: "original", path: file.path, name: "test", thumbnail: file.path,
                                     original: file.path, width: 800, height: 600)
        let photo = PhotoRecord(imported: imported, assetID: "asset", previewPath: file.path, ready: true)
        let store = WorkspaceStore()
        store.photos = [photo]
        store.currentID = photo.id
        store.inspectorTab = "adjust"
        store.sharpDetailSize = SharpDetailSize(canvas: CGSize(width: 600, height: 400), scale: 1)
        store.sharpDetailPoint = CGPoint(x: 0.5, y: 0.5)
        store.sharpDetailLoading = true
        func center() throws -> NSColor {
            let view = SharpDetailView(store: store, photo: store.photos[0], point: CGPoint(x: 0.5, y: 0.5))
                .frame(width: 600, height: 400).background(.black)
            let result = try #require(ImageRenderer(content: view).cgImage)
            let sample = NSBitmapImageRep(cgImage: result).colorAt(x: result.width / 2, y: result.height / 2)
            return try #require(sample?.usingColorSpace(.deviceRGB))
        }
        #expect(try center().blueComponent > 0.8)
        bitmap.setFillColor(NSColor.red.cgColor)
        bitmap.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        let input = try #require(store.sharpDetailInput)
        let red = try #require(bitmap.makeImage())
        store.sharpDetailFrame = (input, red)
        #expect(try center().redComponent > 0.8)
        store.photos[0].parameters.sharpenAmount = 0.7
        #expect(try center().blueComponent > 0.8)
        store.sharpDetailLoading = false
        store.sharpDetailFailed = true
        #expect(try center().blueComponent > 0.8)
    }
}
