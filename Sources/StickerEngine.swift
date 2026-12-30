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

struct StickerGenerationResult {
    let apngURL: URL
    let gifURL: URL
    let apngSizeBytes: Int64
    let gifSizeBytes: Int64
    let finalFPS: Int
    let finalDimension: Int
    let frameCount: Int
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
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let maxTargetBytes: Int64 = 500 * 1024

    /// Generates a stylized, optionally background-removed 512x512 APNG + GIF sticker.
    static func generateSticker(
        from videoURL: URL,
        startTime: Double,
        duration: Double,
        fps: Int,
        style: StickerStyle,
        removeBackground: Bool,
        whiteOutline: Bool,
        caption: String,
        captionPosition: StickerCaptionPosition,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> StickerGenerationResult {
        let asset = AVURLAsset(url: videoURL)
        let assetDuration = try await asset.load(.duration).seconds
        let clampedStart = max(0, min(startTime, max(0, assetDuration - 0.1)))
        let clampedDuration = max(0.5, min(duration, assetDuration - clampedStart))

        let totalFrames = max(2, Int((clampedDuration * Double(fps)).rounded()))
        var times: [CMTime] = []
        times.reserveCapacity(totalFrames)
        for i in 0..<totalFrames {
            let t = clampedStart + (Double(i) / Double(fps))
            times.append(CMTime(seconds: t, preferredTimescale: 600))
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        // Cap decode size to keep Vision & CoreImage fast and memory-friendly.
        generator.maximumSize = CGSize(width: 720, height: 720)

        var rawFrames: [CGImage] = []
        rawFrames.reserveCapacity(totalFrames)

        var index = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            if case .success(_, let image, _) = result {
                rawFrames.append(image)
            }
            index += 1
            onProgress(0.25 * Double(index) / Double(totalFrames))
        }

        guard !rawFrames.isEmpty else {
            throw StickerEngineError.noFramesSampled
        }

        // Process each frame: style -> foreground mask -> outline -> 512x512 canvas -> caption.
        var processedImages: [CGImage] = []
        processedImages.reserveCapacity(rawFrames.count)
        var previousMask: CIImage?

        for (i, frame) in rawFrames.enumerated() {
            try Task.checkCancellation()
            let (rendered, usedMask) = processFrame(
                frame,
                canvasSize: 512,
                style: style,
                removeBackground: removeBackground,
                whiteOutline: whiteOutline,
                caption: caption,
                captionPosition: captionPosition,
                previousMask: previousMask
            )
            if let usedMask {
                previousMask = usedMask
            }
            if let rendered {
                processedImages.append(rendered)
            }
            onProgress(0.25 + 0.55 * Double(i + 1) / Double(rawFrames.count))
        }

        guard !processedImages.isEmpty else {
            throw StickerEngineError.exportFailed(L("貼圖畫面處理失敗"))
        }

        // Encode APNG & GIF, shrinking FPS or dimension if APNG exceeds 500 KB.
        var currentFrames = processedImages
        var currentFPS = fps
        var currentDim = 512

        var apngURL = try writeAPNG(frames: currentFrames, fps: currentFPS)
        var apngSize = fileSize(apngURL)

        // Step 1: reduce FPS if over 500 KB.
        if apngSize > maxTargetBytes && currentFrames.count > 6 {
            let thinned = currentFrames.enumerated().compactMap { $0.offset % 2 == 0 ? $0.element : nil }
            if thinned.count >= 4 {
                currentFrames = thinned
                currentFPS = max(5, currentFPS / 2)
                try? FileManager.default.removeItem(at: apngURL)
                apngURL = try writeAPNG(frames: currentFrames, fps: currentFPS)
                apngSize = fileSize(apngURL)
            }
        }

        // Step 2: scale down canvas if still over 500 KB.
        for targetDim in [384, 320, 256] where apngSize > maxTargetBytes {
            try Task.checkCancellation()
            currentDim = targetDim
            let scaled = currentFrames.compactMap { resizeCGImage($0, to: targetDim) }
            if !scaled.isEmpty {
                currentFrames = scaled
                try? FileManager.default.removeItem(at: apngURL)
                apngURL = try writeAPNG(frames: currentFrames, fps: currentFPS)
                apngSize = fileSize(apngURL)
            }
        }

        onProgress(0.90)
        let gifURL = try writeGIF(frames: currentFrames, fps: currentFPS)
        let gifSize = fileSize(gifURL)
        onProgress(1.0)

        return StickerGenerationResult(
            apngURL: apngURL,
            gifURL: gifURL,
            apngSizeBytes: apngSize,
            gifSizeBytes: gifSize,
            finalFPS: currentFPS,
            finalDimension: currentDim,
            frameCount: currentFrames.count
        )
    }

    /// Generates a quick single-frame thumbnail for the style picker.
    static func stylePreviewThumbnail(from cgImage: CGImage, style: StickerStyle, size: CGFloat = 96) -> UIImage {
        let ci = CIImage(cgImage: cgImage)
        let styled = applyStyle(style, to: ci)
        let extent = styled.extent
        let scale = min(size / max(1, extent.width), size / max(1, extent.height))
        let scaled = styled.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let out = ciContext.createCGImage(scaled, from: scaled.extent) {
            return UIImage(cgImage: out)
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Frame Processing

    private static func processFrame(
        _ cgImage: CGImage,
        canvasSize: Int,
        style: StickerStyle,
        removeBackground: Bool,
        whiteOutline: Bool,
        caption: String,
        captionPosition: StickerCaptionPosition,
        previousMask: CIImage?
    ) -> (CGImage?, CIImage?) {
        let sourceCI = CIImage(cgImage: cgImage)
        let styledCI = applyStyle(style, to: sourceCI).cropped(to: sourceCI.extent)

        var compositedCI = styledCI
        var capturedMask: CIImage?

        if removeBackground {
            let maskCI = foregroundMask(for: cgImage) ?? previousMask
            capturedMask = maskCI
            if let maskCI {
                // Smooth mask edges slightly for cleaner cutout.
                let smoothedMask = maskCI
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: 1.2)
                    .cropped(to: sourceCI.extent)

                let clearBG = CIImage(color: .clear).cropped(to: sourceCI.extent)
                let blend = CIFilter.blendWithMask()
                blend.inputImage = styledCI
                blend.backgroundImage = clearBG
                blend.maskImage = smoothedMask
                if let masked = blend.outputImage {
                    compositedCI = masked.cropped(to: sourceCI.extent)
                }
            }
        }

        guard let subjectCG = ciContext.createCGImage(compositedCI, from: compositedCI.extent) else {
            return (nil, capturedMask)
        }

        let finalCG = renderOnSquareCanvas(
            subjectCG,
            canvasSize: canvasSize,
            whiteOutline: whiteOutline && removeBackground,
            caption: caption,
            captionPosition: captionPosition
        )
        return (finalCG, capturedMask)
    }

    private static func foregroundMask(for cgImage: CGImage) -> CIImage? {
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
            return filter.outputImage ?? input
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
            return (filter.outputImage ?? input).cropped(to: input.extent)
        }
    }

    private static func renderOnSquareCanvas(
        _ subject: CGImage,
        canvasSize: Int,
        whiteOutline: Bool,
        caption: String,
        captionPosition: StickerCaptionPosition
    ) -> CGImage? {
        let size = CGFloat(canvasSize)
        let padding: CGFloat = whiteOutline ? 18 : 8
        let available = size - padding * 2
        let srcW = CGFloat(subject.width)
        let srcH = CGFloat(subject.height)
        let scale = min(available / max(1, srcW), available / max(1, srcH))
        let drawW = srcW * scale
        let drawH = srcH * scale
        let drawRect = CGRect(
            x: (size - drawW) / 2,
            y: (size - drawH) / 2,
            width: drawW,
            height: drawH
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)

        let uiImage = renderer.image { ctx in
            let cgCtx = ctx.cgContext
            cgCtx.clear(CGRect(x: 0, y: 0, width: size, height: size))

            let subjectUI = UIImage(cgImage: subject)

            if whiteOutline {
                // Draw white silhouette at 8 radial offsets to form a 8px sticker border.
                let outlineRadius: CGFloat = 8
                if let tinted = subjectUI.withTintColor(.white, renderingMode: .alwaysTemplate).cgImage {
                    cgCtx.saveGState()
                    let steps = 12
                    for i in 0..<steps {
                        let angle = (CGFloat(i) / CGFloat(steps)) * .pi * 2
                        let dx = cos(angle) * outlineRadius
                        let dy = sin(angle) * outlineRadius
                        let offsetRect = drawRect.offsetBy(dx: dx, dy: dy)
                        UIImage(cgImage: tinted).draw(in: offsetRect)
                    }
                    cgCtx.restoreGState()
                }
            }

            subjectUI.draw(in: drawRect)

            let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedCaption.isEmpty {
                drawCaption(trimmedCaption, position: captionPosition, canvasSize: size)
            }
        }
        return uiImage.cgImage
    }

    private static func drawCaption(_ text: String, position: StickerCaptionPosition, canvasSize: CGFloat) {
        let baseFont = UIFont.systemFont(ofSize: canvasSize * 0.11, weight: .heavy)
        let roundedDescriptor = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
        let font = UIFont(descriptor: roundedDescriptor, size: canvasSize * 0.11)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        let strokeAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            .strokeColor: UIColor.black,
            .strokeWidth: 8.0,
            .foregroundColor: UIColor.white
        ]
        let fillAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            .foregroundColor: UIColor.white
        ]

        let maxTextWidth = canvasSize - 32
        let textRectSize = (text as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: canvasSize * 0.3),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: fillAttributes,
            context: nil
        ).size

        let y: CGFloat = position == .top
            ? 14
            : max(14, canvasSize - textRectSize.height - 16)
        let rect = CGRect(x: 16, y: y, width: maxTextWidth, height: textRectSize.height + 4)

        (text as NSString).draw(in: rect, withAttributes: strokeAttributes)
        (text as NSString).draw(in: rect, withAttributes: fillAttributes)
    }

    // MARK: - APNG & GIF Encoding

    private static func writeAPNG(frames: [CGImage], fps: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sticker_\(UUID().uuidString)")
            .appendingPathExtension("png")

        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw StickerEngineError.exportFailed(L("無法建立 APNG 檔案"))
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyAPNGLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProperties as CFDictionary)

        let delay = 1.0 / Double(max(1, fps))
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyAPNGDelayTime: delay,
                kCGImagePropertyAPNGUnclampedDelayTime: delay
            ]
        ]

        for frame in frames {
            CGImageDestinationAddImage(dest, frame, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(dest) else {
            throw StickerEngineError.exportFailed(L("APNG 編碼失敗"))
        }
        return url
    }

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

    private static func resizeCGImage(_ image: CGImage, to dim: Int) -> CGImage? {
        let size = CGSize(width: dim, height: dim)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
