import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct StickerGenerationResult {
    let apngURL: URL
    let gifURL: URL
    /// nil when the clip cannot fit in 500 KB even at the lowest quality.
    let webp: FittedAnimation?
    let apng: FittedAnimation
    let gifSizeBytes: Int64
    let gifFPS: Int
    let webpSeconds: Double
    /// Background removal was requested but no subject was found in any frame.
    let subjectMissing: Bool
}

enum StickerEngineError: LocalizedError {
    case noFramesSampled
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFramesSampled:
            return L("無法從影片擷取畫面")
        case .exportFailed(let reason):
            return reason
        }
    }
}

// MARK: - On-device Animated Sticker Engine

enum StickerEngine {
    /// Preview frames: smaller and fewer than the export so a change shows up quickly.
    static let previewSide = 720
    static let previewPixels = 256
    static let previewFPS = 8

    // MARK: Export

    /// Generates a stylized, optionally background-removed 512x512 sticker (animated WebP, APNG, GIF).
    static func generateSticker(
        _ request: StickerRequest,
        analyzer: StickerAnalyzer = StickerAnalyzer(),
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> StickerGenerationResult {
        let clip = try await exportClip(request, analyzer: analyzer) { onProgress(0.55 * $0) }
        let images = try StickerRenderer.compose(clip, request: request, pixels: Int(StickerLayout.canvas))
        onProgress(0.75)

        // WhatsApp sticker: animated WebP, at most 500 KB.
        let started = Date()
        let webp = try fitWebP(images, fps: request.fps)
        let webpSeconds = Date().timeIntervalSince(started)
        onProgress(0.90)

        let frames = try pixelFrames(images)
        guard let apng = try StickerCompressor.fit(frames: frames, sourceFPS: request.fps, encode: {
            APNGEncoder.encode(frames: $0, canvasWidth: $1, canvasHeight: $2)
        }) else {
            throw StickerEngineError.exportFailed(L("畫面太複雜，無法壓到 500 KB。請縮短長度或開啟去背。"))
        }
        let apngURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sticker_\(UUID().uuidString)")
            .appendingPathExtension("png")
        try apng.data.write(to: apngURL)
        onProgress(0.95)

        let gifURL = try writeGIF(frames: images, fps: request.fps)
        onProgress(1.0)

        return StickerGenerationResult(
            apngURL: apngURL,
            gifURL: gifURL,
            webp: webp,
            apng: apng,
            gifSizeBytes: fileSize(gifURL),
            gifFPS: request.fps,
            webpSeconds: webpSeconds,
            subjectMissing: request.removeBackground && clip.subjectMissing
        )
    }

    /// The two extra stickers of the one-tap pack: a boomerang, and the alternate look.
    /// A sketch, comic, etc. switches style; the original style plays at double speed instead.
    static func makeVariants(
        _ request: StickerRequest,
        analyzer: StickerAnalyzer = StickerAnalyzer(),
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> [FittedAnimation] {
        let clip = try await exportClip(request, analyzer: analyzer) { onProgress(0.5 * $0) }
        let size = Int(StickerLayout.canvas)
        let normal = try StickerRenderer.compose(clip, request: request, pixels: size)

        // Recompose rather than reorder, so the caption animation runs forward through each variant.
        let indices = Array(normal.indices)
        let boomerang = try StickerRenderer.compose(clip, request: request, pixels: size,
                                                    order: indices + indices.dropFirst().dropLast().reversed())
        let first = try fitted(boomerang, fps: request.fps)
        onProgress(0.75)

        let alternate: [CGImage]
        if request.style == .original {
            alternate = try StickerRenderer.compose(clip, request: request, pixels: size,
                                                    order: Array(stride(from: 0, to: normal.count, by: 2)))
        } else {
            var restyled = request
            restyled.style = request.style == .comic ? .pixel : .comic
            alternate = try StickerRenderer.compose(clip, request: restyled, pixels: size)
        }
        let second = try fitted(alternate, fps: request.fps)
        onProgress(1.0)
        return [first, second]
    }

    // MARK: Preview

    /// Frame times on a fixed 1/8 s grid, so moving the range reuses frames already analyzed.
    static func previewTimes(start: Double, duration: Double, videoDuration: Double) -> [Double] {
        let rate = Double(previewFPS)
        let count = max(2, Int((min(duration, videoDuration) * rate).rounded()))
        let last = max(0, Int((videoDuration * rate).rounded(.down)) - count)
        let first = min(last, max(0, Int((start * rate).rounded())))
        return (0..<count).map { Double(first + $0) / rate }
    }

    /// What the frames and masks depend on; other settings only change how they are composed.
    struct ClipKey: Hashable, Sendable {
        var path: String
        var times: [Double]
        var removeBackground: Bool
        var removeText: Bool
        var selection: InstanceSelection?
    }

    struct Preview: Sendable {
        var key: ClipKey
        var clip: StickerClip
        /// The looping sticker at preview size.
        var frames: [CGImage]
        /// The middle source frame with the objects found on it, for the object picker.
        var reference: CGImage
        var grid: LabelGrid?
        var kept: Set<UInt8>
    }

    /// Renders the low-resolution live preview. Pass the previous result to reuse its masks.
    static func preview(
        _ request: StickerRequest, videoDuration: Double, analyzer: StickerAnalyzer, previous: Preview? = nil
    ) async throws -> Preview {
        let times = previewTimes(start: request.startTime, duration: request.duration, videoDuration: videoDuration)
        let removeText = request.removeBackground && request.removeText
        let key = ClipKey(path: request.videoURL.path, times: times, removeBackground: request.removeBackground,
                          removeText: removeText, selection: request.removeBackground ? request.selection : nil)
        var result: Preview
        if let previous, previous.key == key {
            result = previous
        } else {
            let frames = try await analyzer.frames(url: request.videoURL, times: times, side: previewSide,
                                                   segment: request.removeBackground, detectText: removeText)
            guard !frames.isEmpty else { throw StickerEngineError.noFramesSampled }
            let reference = frames[StickerRenderer.referenceIndex(frames.count)]
            let grid = request.removeBackground ? reference.segmentation?.grid : nil
            result = Preview(key: key, clip: try StickerRenderer.clip(frames, request: request), frames: [],
                             reference: reference.image, grid: grid,
                             kept: grid.map { InstanceTracker.referenceKeep($0, selection: request.selection) } ?? [])
        }
        result.frames = try StickerRenderer.compose(result.clip, request: request, pixels: previewPixels)
        return result
    }

    /// One thumbnail per style: the middle frame after background removal and auto-crop,
    /// without outline or caption.
    static func styleThumbnails(_ clip: StickerClip, request: StickerRequest) throws -> [StickerStyle: CGImage] {
        let middle = StickerRenderer.referenceIndex(clip.frames.count)
        let image = clip.frames[middle], mask = clip.masks[middle]
        // Crop to this frame's own subject so it fills the tile.
        let tile = StickerClip(frames: [image], masks: [mask],
                               crop: StickerRenderer.cropBox(frames: [image], masks: [mask]))
        var thumbnails: [StickerStyle: CGImage] = [:]
        for style in StickerStyle.allCases {
            try Task.checkCancellation()
            var styled = request
            styled.style = style
            styled.outline = nil
            styled.caption = StickerCaption()
            thumbnails[style] = try StickerRenderer.frame(tile, index: 0, request: styled, pixels: 192)
        }
        return thumbnails
    }

    // MARK: Helpers

    private static func exportClip(
        _ request: StickerRequest, analyzer: StickerAnalyzer,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> StickerClip {
        let asset = AVURLAsset(url: request.videoURL)
        let assetDuration = try await asset.load(.duration).seconds
        let start = max(0, min(request.startTime, max(0, assetDuration - 0.1)))
        let duration = max(0.5, min(request.duration, assetDuration - start))
        let count = max(2, Int((duration * Double(request.fps)).rounded()))
        let times = (0..<count).map { start + Double($0) / Double(request.fps) }
        let frames = try await analyzer.frames(url: request.videoURL, times: times, side: StickerRenderer.exportSide,
                                               segment: request.removeBackground,
                                               detectText: request.removeBackground && request.removeText,
                                               onProgress: onProgress)
        guard !frames.isEmpty else { throw StickerEngineError.noFramesSampled }
        return try StickerRenderer.clip(frames, request: request)
    }

    private static func fitted(_ images: [CGImage], fps: Int) throws -> FittedAnimation {
        guard let result = try fitWebP(images, fps: fps) else {
            throw StickerEngineError.exportFailed(L("畫面太複雜，WhatsApp 貼圖無法壓到 500 KB。請縮短長度或開啟去背。"))
        }
        return result
    }

    private static func fitWebP(_ images: [CGImage], fps: Int) throws -> FittedAnimation? {
        try StickerCompressor.fit(frames: try pixelFrames(images), sourceFPS: fps) {
            AnimatedWebPEncoder.encode(frames: $0, canvasWidth: $1, canvasHeight: $2)
        }
    }

    private static func pixelFrames(_ images: [CGImage]) throws -> [PixelFrame] {
        try images.map {
            guard let frame = PixelFrame(cgImage: $0) else {
                throw StickerEngineError.exportFailed(L("貼圖畫面處理失敗"))
            }
            return frame
        }
    }

    // MARK: - GIF Encoding

    private static func writeGIF(frames: [CGImage], fps: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sticker_\(UUID().uuidString)")
            .appendingPathExtension("gif")

        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw StickerEngineError.exportFailed(L("無法建立 GIF 檔案"))
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProperties as CFDictionary)

        let delay = 1.0 / Double(max(1, fps))
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        for frame in frames {
            CGImageDestinationAddImage(dest, frame, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(dest) else {
            throw StickerEngineError.exportFailed(L("GIF 編碼失敗"))
        }
        return url
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
