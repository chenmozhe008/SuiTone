import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// 输出 macOS Vision 精确人像遮罩与前景主体遮罩（8 位灰度 PNG，同输入尺寸）。
/// 用法：vision_mask <input> <person_out.png> <subject_out.png> [face_boxes.json]
/// 点选单个前景实例：vision_mask <input> --instance-at <x> <y> <out.png>（左上角为原点）

func faceBoxes(_ observations: [VNFaceObservation]) -> [[Double]] {
    observations.map { observation in
        let box = observation.boundingBox
        return [Double(box.minX), Double(1 - box.maxY), Double(box.maxX), Double(1 - box.minY)]
    }
}

struct CullSignals: Encodable {
    let faces: [[Double]]
    let labels: [String: Float]
}

func addFaceBoxes(_ candidates: [[Double]], to boxes: inout [[Double]]) {
    for candidate in candidates {
        let area = (candidate[2] - candidate[0]) * (candidate[3] - candidate[1])
        let duplicate = boxes.contains { existing in
            let w = max(0, min(existing[2], candidate[2]) - max(existing[0], candidate[0]))
            let h = max(0, min(existing[3], candidate[3]) - max(existing[1], candidate[1]))
            let existingArea = (existing[2] - existing[0]) * (existing[3] - existing[1])
            return w * h > min(area, existingArea) * 0.55
        }
        if area > 0 && !duplicate { boxes.append(candidate) }
    }
}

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

func instanceID(atX x: Double, y: Double, in mask: CVPixelBuffer) -> Int? {
    guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
          CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
    let width = CVPixelBufferGetWidth(mask)
    let height = CVPixelBufferGetHeight(mask)
    let column = min(Int(x * Double(width)), width - 1)
    let row = min(Int(y * Double(height)), height - 1)
    return Int(base.load(fromByteOffset: row * CVPixelBufferGetBytesPerRow(mask) + column, as: UInt8.self))
}

let args = CommandLine.arguments
guard args.count >= 4 else { exit(2) }
let inputURL = URL(fileURLWithPath: args[1])

guard let src = CGImageSourceCreateWithURL(inputURL as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    exit(1)
}

let handler = VNImageRequestHandler(cgImage: image)
if args[2] == "--cull-signals" {
    guard args.count == 4 else { exit(2) }
    let classification = VNClassifyImageRequest()
    let faceRequest = VNDetectFaceRectanglesRequest()
    try handler.perform([classification, faceRequest])
    var labels: [String: Float] = [:]
    for result in classification.results ?? [] where result.confidence >= 0.04 {
        labels[result.identifier] = max(labels[result.identifier] ?? 0, result.confidence)
    }
    var boxes = faceBoxes(faceRequest.results ?? [])
    let people = labels["people"] ?? 0
    let crowd = labels["crowd"] ?? 0
    let backdrop = max(labels["sign"] ?? 0, labels["screenshot"] ?? 0, labels["banner"] ?? 0)
    if boxes.count < 3 && people >= 0.55 && crowd >= 0.18 && backdrop >= 0.12
        && (labels["podium"] ?? 0) < 0.18 && (labels["auditorium"] ?? 0) < 0.34 {
        // 相机拍下整排合影时，分区看一遍远处的小脸；相邻区域重叠，最后合并重复框。
        for row in 0..<2 {
            for column in 0..<3 {
                let tile = VNDetectFaceRectanglesRequest()
                tile.regionOfInterest = CGRect(x: Double(column) * 0.29, y: Double(row) * 0.4,
                                               width: 0.42, height: 0.6)
                try? handler.perform([tile])
                addFaceBoxes(faceBoxes(tile.results ?? []), to: &boxes)
            }
        }
    }
    let signals = CullSignals(faces: boxes, labels: labels)
    try JSONEncoder().encode(signals).write(to: URL(fileURLWithPath: args[3]))
    exit(0)
}
let fgReq = VNGenerateForegroundInstanceMaskRequest()
if args[2] == "--instance-at" {
    guard args.count == 6,
          let x = Double(args[3]), let y = Double(args[4]),
          (0...1).contains(x), (0...1).contains(y) else { exit(2) }
    try handler.perform([fgReq])
    if let observation = fgReq.results?.first,
       let id = instanceID(atX: x, y: y, in: observation.instanceMask),
       observation.allInstances.contains(id) {
        let mask = try observation.generateScaledMaskForImage(forInstances: IndexSet(integer: id), from: handler)
        try writeGray(mask, to: URL(fileURLWithPath: args[5]))
    }
    exit(0)
}

let personURL = URL(fileURLWithPath: args[2])
let subjectURL = URL(fileURLWithPath: args[3])
let personReq = VNGeneratePersonSegmentationRequest()
personReq.qualityLevel = .accurate
personReq.outputPixelFormat = kCVPixelFormatType_OneComponent8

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
        let boxes = faceBoxes(request.results ?? [])
        if let encoded = try? JSONEncoder().encode(boxes) {
            try? encoded.write(to: URL(fileURLWithPath: args[4]))
        }
    }
}
