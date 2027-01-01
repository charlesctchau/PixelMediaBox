import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - Turns analyzed frames into sticker frames (preview, thumbnails and export share this path)

/// Source frames with the final subject masks and the shared crop box.
struct StickerClip: @unchecked Sendable {
    var frames: [CGImage]
    var masks: [CIImage?]
    /// Square around the subject across all frames; nil keeps the full frame.
    var crop: CGRect?

    var subjectMissing: Bool { masks.allSatisfy { $0 == nil } }
}

enum StickerRenderer {
    /// Long side of the frames the export works on.
    static let exportSide = 1280
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func referenceIndex(_ count: Int) -> Int { count / 2 }

    // MARK: Subject

    /// Applies the object selection and text removal to every mask and computes the crop box.
    static func clip(_ frames: [AnalyzedFrame], request: StickerRequest) throws -> StickerClip {
        let images = frames.map(\.image)
        guard request.removeBackground, !frames.isEmpty else {
            return StickerClip(frames: images, masks: images.map { _ in nil }, crop: nil)
        }
        let kept = InstanceTracker.track(frames.map { $0.segmentation?.grid },
                                         reference: referenceIndex(frames.count), selection: request.selection)
        var masks: [CIImage?] = try zip(frames, kept).map { frame, instances in
            try Task.checkCancellation()
            // Smooth mask edges slightly for a cleaner cutout.
            return frame.segmentation?.mask(instances).map { mask in
                let extent = CGRect(x: 0, y: 0, width: frame.image.width, height: frame.image.height)
                let sigma = 1.2 * Double(max(frame.image.width, frame.image.height)) / Double(exportSide)
                return mask.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
            }
        }
        // A frame without a detection borrows its neighbour's mask.
        for i in masks.indices.dropFirst() where masks[i] == nil { masks[i] = masks[i - 1] }
        for i in masks.indices.dropLast().reversed() where masks[i] == nil { masks[i] = masks[i + 1] }

        if request.removeText {
            var detected: [Int: [CGRect]] = [:]
            for (i, frame) in frames.enumerated() { detected[i] = frame.textBoxes }
            let boxes = TextBoxes.interpolate(detected, count: frames.count)
            masks = zip(masks, zip(images, boxes)).map { mask, pair in
                mask.map { erase(pair.1, from: $0, size: CGSize(width: pair.0.width, height: pair.0.height)) }
            }
        }

        return StickerClip(frames: images, masks: masks, crop: cropBox(frames: images, masks: masks))
    }

    /// Square around everything the masks keep, across all frames.
    static func cropBox(frames: [CGImage], masks: [CIImage?]) -> CGRect? {
        var union: CGRect?
        for (image, mask) in zip(frames, masks) {
            guard let mask, let cut = cutOut(CIImage(cgImage: image), mask: mask),
                  let bounds = StickerLayout.alphaBounds(cut) else { continue }
            union = union?.union(bounds) ?? bounds
        }
        let size = CGSize(width: frames[0].width, height: frames[0].height)
        return union.map { StickerLayout.cropSquare(subject: $0, source: size) }
    }

    private static func erase(_ boxes: [CGRect], from mask: CIImage, size: CGSize) -> CIImage {
        boxes.reduce(mask) { result, box in
            // Core Image puts the origin at the bottom left. Pad to cover glyph strokes and shadows.
            let pad = box.height * size.height * 0.08
            let rect = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                              width: box.width * size.width, height: box.height * size.height).insetBy(dx: -pad, dy: -pad)
            return CIImage(color: .black).cropped(to: rect).composited(over: result).cropped(to: mask.extent)
        }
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

    // MARK: Composition

    /// Style, background removal, auto-crop, outline and caption on a square canvas of `pixels`.
    static func compose(_ clip: StickerClip, request: StickerRequest, pixels: Int) throws -> [CGImage] {
        try clip.frames.indices.map { i in
            try Task.checkCancellation()
            return try frame(clip, index: i, request: request, pixels: pixels)
        }
    }

    static func frame(_ clip: StickerClip, index: Int, request: StickerRequest, pixels: Int) throws -> CGImage {
        let source = clip.frames[index]
        let mask = clip.masks[index]
        let styled = stylized(CIImage(cgImage: source), style: request.style)
        guard let subject = cutOut(styled, mask: mask),
              let image = render(subject, crop: clip.crop, request: request,
                                 outline: mask == nil ? nil : request.outline, pixels: pixels) else {
            throw StickerEngineError.exportFailed(L("貼圖畫面處理失敗"))
        }
        return image
    }

    /// Edge filters draw lines of a fixed pixel width, so smaller preview frames are styled at the
    /// export size and scaled back; the preview then matches the export.
    private static func stylized(_ input: CIImage, style: StickerStyle) -> CIImage {
        guard style != .original else { return input }
        let longest = max(input.extent.width, input.extent.height)
        let up = longest < CGFloat(exportSide) * 0.9 && style != .pixel ? CGFloat(exportSide) / longest : 1
        let large = up == 1 ? input : input.transformed(by: CGAffineTransform(scaleX: up, y: up))
        let output = applyStyle(style, to: large).cropped(to: large.extent)
        if up == 1 { return output }
        return output.transformed(by: CGAffineTransform(scaleX: 1 / up, y: 1 / up)).cropped(to: input.extent)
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
            return multiply.outputImage ?? posterized
        case .pixel:
            let filter = CIFilter.pixellate()
            filter.inputImage = input
            filter.scale = max(4, Float(min(input.extent.width, input.extent.height)) / 42.0)
            return filter.outputImage ?? input
        case .sketch:
            let filter = CIFilter.lineOverlay()
            filter.inputImage = input
            filter.edgeIntensity = 1.2
            filter.threshold = 0.08
            filter.contrast = 50
            // The filter draws black lines on transparency; put them on white paper.
            let paper = CIImage(color: .white).cropped(to: input.extent)
            return filter.outputImage?.composited(over: paper) ?? input
        }
    }

    private static func render(_ subject: CGImage, crop: CGRect?, request: StickerRequest,
                               outline: StickerOutline?, pixels: Int) -> CGImage? {
        let size = StickerLayout.canvas
        let caption = request.caption.trimmed
        let onTop = request.caption.position == .top
        let area = StickerLayout.subjectArea(hasCaption: !caption.isEmpty, captionOnTop: onTop)
        let drawRect = StickerLayout.imageRect(source: CGSize(width: subject.width, height: subject.height), crop: crop, area: area)
        let scale = CGFloat(pixels) / size

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format)
        func canvas(_ draw: (CGContext) -> Void) -> CGImage? {
            renderer.image { ctx in
                // Geometry below is in 512 canvas units whatever the output size.
                ctx.cgContext.scaleBy(x: scale, y: scale)
                draw(ctx.cgContext)
            }.cgImage
        }
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)

        guard let layer = canvas({ context in
            context.clip(to: area)
            UIImage(cgImage: subject).draw(in: drawRect)
        }) else { return nil }
        let border = outline.flatMap { border(around: layer, outline: $0, radius: $0.radius * scale) }

        return canvas { _ in
            if let border { UIImage(cgImage: border).draw(in: bounds) }
            UIImage(cgImage: layer).draw(in: bounds)
            if !caption.isEmpty {
                drawCaption(request.caption, in: StickerLayout.captionBand(onTop: onTop))
            }
        }
    }

    /// Dilates the alpha of the subject layer and fills it with the outline color.
    private static func border(around layer: CGImage, outline: StickerOutline, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: layer)
        let tint = CIFilter.colorMatrix()
        tint.inputImage = input
        tint.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        tint.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        tint.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        tint.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let flat = tint.outputImage?.cropped(to: input.extent) else { return nil }
        let dilate = CIFilter.morphologyMaximum()
        dilate.inputImage = flat
        dilate.radius = Float(radius)
        guard let shape = dilate.outputImage,
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let color = CIColor(red: outline.color.red, green: outline.color.green, blue: outline.color.blue,
                                  colorSpace: sRGB) else { return nil }
        let fill = CIFilter.sourceInCompositing()
        fill.inputImage = CIImage(color: color).cropped(to: input.extent)
        fill.backgroundImage = shape
        guard let output = fill.outputImage else { return nil }
        return ciContext.createCGImage(output, from: input.extent)
    }

    // MARK: Caption

    private static func color(_ rgb: StickerRGB) -> UIColor {
        UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    static func captionFont(_ preset: StickerCaptionPreset, size: CGFloat) -> UIFont {
        func system(_ weight: UIFont.Weight, _ design: UIFontDescriptor.SystemDesign) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return UIFont(descriptor: base.fontDescriptor.withDesign(design) ?? base.fontDescriptor, size: size)
        }
        switch preset {
        case .cute: return system(.heavy, .rounded)
        case .comic: return system(.heavy, .default)
        case .pop: return system(.bold, .default)
        case .handwriting: return system(.medium, .rounded)
        case .minimal: return system(.semibold, .default)
        }
    }

    /// Extra layers under the fill: (stroke color, stroke width in percent of the point size, offset).
    private static func strokes(_ caption: StickerCaption) -> [(UIColor, Double, CGFloat)] {
        let fill = caption.color
        switch caption.preset {
        case .cute:
            let edge = fill == .white ? StickerRGB(hex: 0xFF5C8A) : .white
            return [(color(edge), 18, 0)]
        case .comic:
            let edge: StickerRGB = fill == .black ? .white : .black
            return [(color(edge), 22, 0)]
        case .pop:
            // A contrasting stroke over a hard offset shadow.
            let pairs: [UInt32: UInt32] = [0xFFFFFF: 0xFF2D55, 0x111111: 0xFFD60A, 0xFF4D6D: 0xFFF3B0,
                                           0xFFD60A: 0x2F2FA2, 0x2F80ED: 0xFFFFFF, 0x34C759: 0x111111]
            let edge = color(pairs[fill.hex].map(StickerRGB.init(hex:)) ?? (fill.isLight ? .black : .white))
            return [(color(.black), 16, 5), (edge, 16, 0)]
        case .handwriting:
            return [(color(fill.isLight ? .black : .white), 9, 0)]
        case .minimal:
            return []
        }
    }

    /// Centers the caption in its band, shrinking long text until it fits.
    private static func drawCaption(_ caption: StickerCaption, in band: CGRect) {
        let text = caption.trimmed as NSString
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let box = band.insetBy(dx: 20, dy: 6)
        var pointSize: CGFloat = 56
        var attributes: [NSAttributedString.Key: Any] = [:]
        var height: CGFloat = 0
        repeat {
            attributes = [.font: captionFont(caption.preset, size: pointSize), .paragraphStyle: paragraph,
                          .foregroundColor: color(caption.color)]
            // Slant with an attribute: Chinese, Japanese and Korean have no italic faces.
            if caption.preset == .handwriting { attributes[.obliqueness] = 0.2 }
            height = text.boundingRect(
                with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil
            ).height.rounded(.up)
            pointSize -= 2
        } while height > box.height && pointSize > 14

        let rect = CGRect(x: box.minX, y: box.midY - min(height, box.height) / 2, width: box.width, height: min(height, box.height))
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        for (edge, width, offset) in strokes(caption) {
            var stroke = attributes
            stroke[.strokeColor] = edge
            stroke[.foregroundColor] = edge
            stroke[.strokeWidth] = -width
            text.draw(with: rect.offsetBy(dx: offset, dy: offset), options: options, attributes: stroke, context: nil)
        }
        if caption.preset == .minimal {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(caption.color.isLight ? 0.75 : 0.35)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = CGSize(width: 0, height: 3)
            attributes[.shadow] = shadow
        }
        text.draw(with: rect, options: options, attributes: attributes, context: nil)
    }
}
