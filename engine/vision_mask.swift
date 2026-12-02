import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// 输出 macOS Vision 精确人像遮罩与前景主体遮罩（8 位灰度 PNG，同输入尺寸）。
/// 用法：vision_mask <input> <person_out.png> <subject_out.png> [face_boxes.json]

func writeGray(_ buffer: CVPixelBuffer, to url: URL) throws {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    let row = CVPixelBufferGetBytesPerRow(buffer)
    let fmt = CVPixelBufferGetPixelFormatType(buffer)
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }

    var out = [UInt8](repeating: 0, count: width * height)
    if fmt == kCVPixelFormatType_OneComponent32Float {
        for y in 0..<height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0..<width {
                let v = min(max(line[x], 0), 1)
                out[y * width + x] = UInt8(v * 255.0 + 0.5)
            }
        }
    } else {
        for y in 0..<height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                out[y * width + x] = line[x]
            }
        }
    }
    let space = CGColorSpaceCreateDeviceGray()
    guard let provider = CGDataProvider(data: Data(out) as CFData),
          let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                           bytesPerRow: width, space: space, bitmapInfo: CGBitmapInfo(rawValue: 0),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return
    }
    CGImageDestinationAddImage(dest, cg, nil)
    CGImageDestinationFinalize(dest)
}

let args = CommandLine.arguments
guard args.count >= 4 else { exit(2) }
let inputURL = URL(fileURLWithPath: args[1])
let personURL = URL(fileURLWithPath: args[2])
let subjectURL = URL(fileURLWithPath: args[3])

guard let src = CGImageSourceCreateWithURL(inputURL as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    exit(1)
}

let handler = VNImageRequestHandler(cgImage: image)
let personReq = VNGeneratePersonSegmentationRequest()
personReq.qualityLevel = .accurate
personReq.outputPixelFormat = kCVPixelFormatType_OneComponent8

let fgReq = VNGenerateForegroundInstanceMaskRequest()
try? handler.perform([personReq, fgReq])

if let pObs = personReq.results?.first {
    try? writeGray(pObs.pixelBuffer, to: personURL)
}
if let fObs = fgReq.results?.first, !fObs.allInstances.isEmpty {
    if let scaled = try? fObs.generateScaledMaskForImage(forInstances: fObs.allInstances, from: handler) {
        try? writeGray(scaled, to: subjectURL)
    }
}

if args.count > 4 {
    let request = VNDetectFaceRectanglesRequest()
    if (try? handler.perform([request])) != nil {
        let boxes = (request.results ?? []).map { observation in
            let box = observation.boundingBox
            return [Double(box.minX), Double(1 - box.maxY), Double(box.maxX), Double(1 - box.minY)]
        }
        if let encoded = try? JSONEncoder().encode(boxes) {
            try? encoded.write(to: URL(fileURLWithPath: args[4]))
        }
    }
}
