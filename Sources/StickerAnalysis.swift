import AVFoundation
import CoreImage
import Foundation
import Vision

// MARK: - Frame decoding and on-device detection (cached, so settings changes do not repeat it)

/// Objects found in one frame.
struct FrameSegmentation: @unchecked Sendable {
    let grid: LabelGrid
    /// Full-resolution soft mask of the given instances.
    let mask: @Sendable (Set<UInt8>) -> CIImage?
}

typealias StickerSegmenter = @Sendable (CGImage) -> FrameSegmentation?

struct AnalyzedFrame: Sendable {
    let image: CGImage
    var segmentation: FrameSegmentation?
    /// nil until text detection ran on this frame.
    var textBoxes: [CGRect]?
}

enum StickerVision {
    private final class Detection: @unchecked Sendable {
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler

        init(observation: VNInstanceMaskObservation, handler: VNImageRequestHandler) {
            self.observation = observation
            self.handler = handler
        }
    }

    @Sendable static func segment(_ image: CGImage) -> FrameSegmentation? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first,
              let grid = labelGrid(observation.instanceMask) else { return nil }
        let detection = Detection(observation: observation, handler: handler)
        return FrameSegmentation(grid: grid) { kept in
            let instances = IndexSet(kept.map(Int.init)).intersection(detection.observation.allInstances)
            guard !instances.isEmpty,
                  let buffer = try? detection.observation.generateScaledMaskForImage(forInstances: instances,
                                                                                     from: detection.handler)
            else { return nil }
            return CIImage(cvPixelBuffer: buffer)
        }
    }

    private static func labelGrid(_ buffer: CVPixelBuffer) -> LabelGrid? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let side = LabelGrid.side
        var labels = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            let row = (y * height / side) * stride
            for x in 0..<side { labels[y * side + x] = pixels[row + x * width / side] }
        }
        return LabelGrid(width: side, height: side, labels: labels)
    }

    /// Text regions in 0...1 coordinates, origin at the top left.
    @Sendable static func textBoxes(_ image: CGImage) -> [CGRect] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "zh-Hans", "ja-JP", "ko-KR", "en-US"]
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return [] }
        return (request.results ?? []).map {
            let box = $0.boundingBox
            return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }
    }
}

/// Decodes frames and runs detection once per frame time; later settings changes reuse the results.
actor StickerAnalyzer {
    private struct Key: Hashable {
        let path: String
        let milliseconds: Int
        let side: Int
    }

    private let segmenter: StickerSegmenter
    private let limit: Int
    private var cache: [Key: AnalyzedFrame] = [:]
    private var order: [Key] = []

    init(segmenter: @escaping StickerSegmenter = StickerVision.segment, limit: Int = 48) {
        self.segmenter = segmenter
        self.limit = limit
    }

    /// Frames at `times`, segmented and text-scanned as requested. Every third frame is scanned for text.
    func frames(
        url: URL, times: [Double], side: Int, segment: Bool, detectText: Bool,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [AnalyzedFrame] {
        let keys = times.map { Key(path: url.path, milliseconds: Int(($0 * 1000).rounded()), side: side) }
        let missing = zip(keys, times).filter { cache[$0.0] == nil }
        var decoded: [Key: AnalyzedFrame] = [:]
        if !missing.isEmpty {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
            generator.maximumSize = CGSize(width: side, height: side)
            let requested = missing.map { CMTime(seconds: $0.1, preferredTimescale: 600) }
            var index = 0
            for await result in generator.images(for: requested) {
                try Task.checkCancellation()
                if case .success(let time, let image, _) = result,
                   let i = requested.firstIndex(of: time) {
                    decoded[missing[i].0] = AnalyzedFrame(image: image)
                }
                index += 1
                onProgress?(0.4 * Double(index) / Double(missing.count))
            }
        }

        var result: [AnalyzedFrame] = []
        var resultKeys: [Key] = []
        for key in keys {
            guard let frame = cache[key] ?? decoded[key] else { continue }
            result.append(frame)
            resultKeys.append(key)
        }
        for i in result.indices {
            try Task.checkCancellation()
            if segment, result[i].segmentation == nil { result[i].segmentation = segmenter(result[i].image) }
            if detectText, result[i].textBoxes == nil, i % 3 == 0 || i == result.count - 1 {
                result[i].textBoxes = StickerVision.textBoxes(result[i].image)
            }
            store(result[i], for: resultKeys[i])
            onProgress?(0.4 + 0.6 * Double(i + 1) / Double(result.count))
        }
        return result
    }

    private func store(_ frame: AnalyzedFrame, for key: Key) {
        if cache.updateValue(frame, forKey: key) == nil { order.append(key) }
        while order.count > limit { cache[order.removeFirst()] = nil }
    }
}
