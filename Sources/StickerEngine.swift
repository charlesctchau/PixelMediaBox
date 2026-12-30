import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - Sticker Style & Caption Options

enum StickerStyle: String, CaseIterable, Identifiable {
    case original = "原圖"
    case comic = "漫畫"
    case cartoon = "卡通"
    case pixel = "像素"
    case sketch = "素描"

    var id: String { rawValue }
}

enum StickerCaptionPosition: String, CaseIterable, Identifiable {
    case bottom = "底部"
    case top = "頂部"

    var id: String { rawValue }
}

struct StickerRequest: Sendable {
    var videoURL: URL
    var startTime: Double
    var duration: Double
    var fps: Int
    var style: StickerStyle
    var removeBackground: Bool
    var whiteOutline: Bool
    var caption: String
    var captionPosition: StickerCaptionPosition
}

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
    typealias Masker = @Sendable (CGImage) -> CIImage?

    /// Decoded source frames with their subject masks and the shared crop box.
    struct Clip {
        var frames: [CGImage]
        var masks: [CIImage?]
        /// Square around the subject across all frames; nil keeps the full frame.
        var crop: CGRect?
    }

    /// Large enough that a cropped subject stays sharp, small enough for memory. Previews decode at the
    /// same size because some filters draw lines of a fixed pixel width.
    private static let decodeSize = CGSize(width: 1280, height: 1280)
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: Export

    /// Generates a stylized, optionally background-removed 512x512 sticker (animated WebP, APNG, GIF).
    static func generateSticker(
        _ request: StickerRequest,
        masker: Masker = StickerEngine.foregroundMask,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> StickerGenerationResult {
        let clip = try await prepare(request, masker: masker) { onProgress(0.55 * $0) }
        let images = try compose(clip, request: request)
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
            subjectMissing: request.removeBackground && clip.masks.allSatisfy { $0 == nil }
        )
    }

    /// The two extra stickers of the one-tap pack: a boomerang, and the alternate look.
    /// A sketch, comic, etc. switches style; the original style plays at double speed instead.
    static func makeVariants(
        _ request: StickerRequest,
        masker: Masker = StickerEngine.foregroundMask,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> [FittedAnimation] {
        let clip = try await prepare(request, masker: masker) { onProgress(0.5 * $0) }
        let normal = try compose(clip, request: request)

        let boomerang = normal + normal.dropFirst().dropLast().reversed()
        let first = try fitted(boomerang, fps: request.fps)
        onProgress(0.75)

        let alternate: [CGImage]
        if request.style == .original {
            alternate = stride(from: 0, to: normal.count, by: 2).map { normal[$0] }
        } else {
            var restyled = request
            restyled.style = request.style == .comic ? .pixel : .comic
            alternate = try compose(clip, request: restyled)
        }
        let second = try fitted(alternate, fps: request.fps)
        onProgress(1.0)
        return [first, second]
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

    // MARK: Style previews

    /// One thumbnail per style from the middle of the selected range, through the export pipeline.
    static func stylePreviews(
        _ request: StickerRequest,
        masker: Masker = StickerEngine.foregroundMask
    ) async throws -> [StickerStyle: UIImage] {
        let asset = AVURLAsset(url: request.videoURL)
        let total = try await asset.load(.duration).seconds
        let start = max(0, min(request.startTime, total))
        let middle = start + max(0, min(request.duration, total - start)) / 2

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = decodeSize
        let frame = try await generator.image(at: CMTime(seconds: middle, preferredTimescale: 600)).image
        let clip = makeClip([frame], removeBackground: request.removeBackground, masker: masker)

        var previews: [StickerStyle: UIImage] = [:]
        for style in StickerStyle.allCases {
            try Task.checkCancellation()
            var styled = request
            styled.style = style
            styled.caption = ""
            let image = UIImage(cgImage: try compose(clip, request: styled)[0])
            previews[style] = image.preparingThumbnail(of: CGSize(width: 192, height: 192)) ?? image
        }
        return previews
    }

    // MARK: Pipeline

    private static func prepare(
        _ request: StickerRequest,
        masker: Masker,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Clip {
        let asset = AVURLAsset(url: request.videoURL)
        let assetDuration = try await asset.load(.duration).seconds
        let start = max(0, min(request.startTime, max(0, assetDuration - 0.1)))
        let duration = max(0.5, min(request.duration, assetDuration - start))
        let count = max(2, Int((duration * Double(request.fps)).rounded()))
        let times = (0..<count).map { CMTime(seconds: start + Double($0) / Double(request.fps), preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.maximumSize = decodeSize

        var frames: [CGImage] = []
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            if case .success(_, let image, _) = result { frames.append(image) }
            onProgress(0.4 * Double(frames.count) / Double(count))
        }
        guard !frames.isEmpty else { throw StickerEngineError.noFramesSampled }
        let clip = makeClip(frames, removeBackground: request.removeBackground, masker: masker)
        try Task.checkCancellation()
        onProgress(1.0)
        return clip
    }

    /// Masks every frame and computes the crop box from the union of all subjects.
    private static func makeClip(_ frames: [CGImage], removeBackground: Bool, masker: Masker) -> Clip {
        guard removeBackground else { return Clip(frames: frames, masks: frames.map { _ in nil }, crop: nil) }
        var masks = frames.map { frame in
            // Smooth mask edges slightly for a cleaner cutout.
            masker(frame).map { mask in
                mask.clampedToExtent().applyingGaussianBlur(sigma: 1.2)
                    .cropped(to: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            }
        }
        // A frame without a detection borrows its neighbour's mask.
        for i in masks.indices.dropFirst() where masks[i] == nil { masks[i] = masks[i - 1] }
        for i in masks.indices.dropLast().reversed() where masks[i] == nil { masks[i] = masks[i + 1] }

        var union: CGRect?
        for (frame, mask) in zip(frames, masks) {
            guard let mask, let cut = cutOut(CIImage(cgImage: frame), mask: mask),
                  let bounds = StickerLayout.alphaBounds(cut) else { continue }
            union = union?.union(bounds) ?? bounds
        }
        let size = CGSize(width: frames[0].width, height: frames[0].height)
        return Clip(frames: frames, masks: masks, crop: union.map { StickerLayout.cropSquare(subject: $0, source: size) })
    }

    private static func cutOut(_ image: CIImage, mask: CIImage?) -> CGImage? {
        var output = image
        if let mask {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = image
            blend.backgroundImage = CIImage(color: .clear).cropped(to: image.extent)
            blend.maskImage = mask
            output = blend.outputImage ?? image
        }
        return ciContext.createCGImage(output, from: image.extent)
    }

    /// Style, background removal, auto-crop, outline and caption on the 512x512 canvas.
    private static func compose(_ clip: Clip, request: StickerRequest) throws -> [CGImage] {
        try zip(clip.frames, clip.masks).map { frame, mask in
            try Task.checkCancellation()
            let source = CIImage(cgImage: frame)
            let styled = applyStyle(request.style, to: source).cropped(to: source.extent)
            guard let subject = cutOut(styled, mask: mask),
                  let image = render(subject, crop: clip.crop, request: request, outline: request.whiteOutline && mask != nil) else {
                throw StickerEngineError.exportFailed(L("貼圖畫面處理失敗"))
            }
            return image
        }
    }

    @Sendable static func foregroundMask(for cgImage: CGImage) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return nil }
            let pixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
            return CIImage(cvPixelBuffer: pixelBuffer)
        } catch {
            return nil
        }
    }

    private static func applyStyle(_ style: StickerStyle, to input: CIImage) -> CIImage {
        switch style {
        case .original:
            return input
        case .comic:
            let filter = CIFilter.comicEffect()
            filter.inputImage = input
            return (filter.outputImage ?? input).cropped(to: input.extent)
        case .cartoon:
            let posterize = CIFilter.colorPosterize()
            posterize.inputImage = input
            posterize.levels = 6
            let posterized = posterize.outputImage ?? input

            let edges = CIFilter.edges()
            edges.inputImage = input
            edges.intensity = 2.5
            guard let edgeImage = edges.outputImage else { return posterized }

            // Darken edges over posterized colors.
            let invert = CIFilter.colorInvert()
            invert.inputImage = edgeImage
            let multiply = CIFilter.multiplyCompositing()
            multiply.inputImage = invert.outputImage ?? edgeImage
            multiply.backgroundImage = posterized
            return (multiply.outputImage ?? posterized).cropped(to: input.extent)
        case .pixel:
            let filter = CIFilter.pixellate()
            filter.inputImage = input
            filter.scale = max(8, Float(min(input.extent.width, input.extent.height)) / 42.0)
            return (filter.outputImage ?? input).cropped(to: input.extent)
        case .sketch:
            let filter = CIFilter.lineOverlay()
            filter.inputImage = input
            filter.edgeIntensity = 1.2
            filter.threshold = 0.08
            filter.contrast = 50
            // The filter draws black lines on transparency; put them on white paper.
            let paper = CIImage(color: .white).cropped(to: input.extent)
            return (filter.outputImage?.composited(over: paper) ?? input).cropped(to: input.extent)
        }
    }

    private static func render(_ subject: CGImage, crop: CGRect?, request: StickerRequest, outline: Bool) -> CGImage? {
        let size = StickerLayout.canvas
        let caption = request.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let onTop = request.captionPosition == .top
        let area = StickerLayout.subjectArea(hasCaption: !caption.isEmpty, captionOnTop: onTop)
        let drawRect = StickerLayout.imageRect(source: CGSize(width: subject.width, height: subject.height), crop: crop, area: area)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)

        return renderer.image { ctx in
            let cgCtx = ctx.cgContext
            let image = UIImage(cgImage: subject)

            cgCtx.saveGState()
            cgCtx.clip(to: area)
            if outline {
                // Draw a white silhouette at radial offsets to form an 8 px sticker border.
                let silhouette = image.withTintColor(.white, renderingMode: .alwaysOriginal)
                let steps = 12
                for i in 0..<steps {
                    let angle = (CGFloat(i) / CGFloat(steps)) * .pi * 2
                    silhouette.draw(in: drawRect.offsetBy(dx: cos(angle) * 8, dy: sin(angle) * 8))
                }
            }
            image.draw(in: drawRect)
            cgCtx.restoreGState()

            if !caption.isEmpty {
                drawCaption(caption, in: StickerLayout.captionBand(onTop: onTop))
            }
        }.cgImage
    }

    /// Centers the caption in its band, shrinking long text until it fits.
    private static func drawCaption(_ text: String, in band: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let box = band.insetBy(dx: 16, dy: 6)
        var pointSize: CGFloat = 56
        var attributes: [NSAttributedString.Key: Any] = [:]
        var height: CGFloat = 0
        repeat {
            let base = UIFont.systemFont(ofSize: pointSize, weight: .heavy)
            let font = UIFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: pointSize)
            attributes = [.font: font, .paragraphStyle: paragraph, .foregroundColor: UIColor.white]
            height = (text as NSString).boundingRect(
                with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil
            ).height.rounded(.up)
            pointSize -= 2
        } while height > box.height && pointSize > 14

        let rect = CGRect(x: box.minX, y: box.midY - min(height, box.height) / 2, width: box.width, height: min(height, box.height))
        var stroke = attributes
        stroke[.strokeColor] = UIColor.black
        stroke[.strokeWidth] = 12.0
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: stroke, context: nil)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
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
