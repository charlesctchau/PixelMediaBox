import UIKit

// MARK: - Caption looks and per-frame drawing (512 canvas units)

/// Lays a caption out once and draws it on each frame with that frame's motion.
final class CaptionPainter {
    static let bundledFont = "jf-openhuninn-2.1"

    let characterCount: Int

    private let caption: StickerCaption
    private let text: String
    private let scale: CGFloat
    private let pointSize: CGFloat
    private let textSize: CGSize
    private let center: CGPoint
    private let fit: CGFloat
    /// One image per number of visible characters.
    private var sprites: [Int: UIImage] = [:]

    private static let maxWidth: CGFloat = 456
    private static let maxFontSize: CGFloat = 58
    /// Room around the text for strokes, shadows and extrusion.
    private static let margin: CGFloat = 18

    private var baseAngle: CGFloat { caption.preset == .comic ? -.pi / 30 : 0 }

    init?(_ caption: StickerCaption, scale: CGFloat) {
        let text = caption.trimmed
        guard !text.isEmpty else { return nil }
        self.caption = caption
        self.text = text
        self.scale = scale
        characterCount = text.count

        // Shrink long text until it fits the band.
        let band = StickerLayout.captionBand(onTop: caption.position == .top)
        var size = Self.maxFontSize
        var measured = CGSize.zero
        repeat {
            measured = Self.attributed(text, caption: caption, size: size, visible: nil, pass: .fill(.black))
                .boundingRect(with: CGSize(width: Self.maxWidth, height: .greatestFiniteMagnitude),
                              options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
            measured = CGSize(width: measured.width.rounded(.up), height: measured.height.rounded(.up))
            size -= 2
        } while measured.height > band.height - 8 && size > 14
        pointSize = size + 2
        textSize = measured

        // Shrink again so that the tilted and animated caption stays on the canvas.
        let angle = abs(caption.preset == .comic ? CGFloat.pi / 30 : 0)
            + (caption.animation == .wiggle ? CaptionMotion.wiggleAngle : 0)
        let grow = caption.animation == .pulse ? 1 + CaptionMotion.pulseAmount : 1
        let rise = caption.animation == .bounce ? CaptionMotion.bounceHeight : 0
        let padded = CGSize(width: measured.width + 16, height: measured.height + 10)
        let box = CGSize(width: (padded.width * cos(angle) + padded.height * sin(angle)) * grow,
                         height: (padded.width * sin(angle) + padded.height * cos(angle)) * grow)
        fit = min(1, (StickerLayout.canvas - 8) / box.width, (band.height + 28) / box.height)
        let half = box.height * fit / 2
        center = CGPoint(x: band.midX, y: min(StickerLayout.canvas - half - 2, max(half + rise + 2, band.midY)))
    }

    /// Draws into a context whose coordinates are the 512 canvas.
    func draw(_ motion: CaptionMotion) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let visible = motion.visibleCharacters ?? characterCount
        let sprite = sprites[visible] ?? makeSprite(visible: visible)
        sprites[visible] = sprite
        context.saveGState()
        context.translateBy(x: center.x, y: center.y + motion.offsetY)
        context.rotate(by: baseAngle + motion.angle)
        context.scaleBy(x: fit * motion.scale, y: fit * motion.scale)
        sprite.draw(in: CGRect(x: -sprite.size.width / 2, y: -sprite.size.height / 2,
                               width: sprite.size.width, height: sprite.size.height))
        context.restoreGState()
    }

    // MARK: Looks

    private enum Pass {
        case fill(UIColor)
        /// Width is the part of the stroke outside the glyph, in canvas units.
        case stroke(UIColor, CGFloat)
    }

    static func font(_ preset: StickerCaptionPreset, size: CGFloat, downloaded: String?) -> UIFont {
        func system(_ weight: UIFont.Weight, _ design: UIFontDescriptor.SystemDesign = .default) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return UIFont(descriptor: base.fontDescriptor.withDesign(design) ?? base.fontDescriptor, size: size)
        }
        switch preset {
        // Glyphs the bundled font lacks (Korean, Simplified Chinese) fall back to the system font.
        case .cute: return UIFont(name: bundledFont, size: size) ?? system(.heavy, .rounded)
        case .comic, .pop: return system(.black)
        case .threeD: return system(.heavy, .rounded)
        case .minimal: return system(.semibold)
        default: return downloaded.flatMap { UIFont(name: $0, size: size) } ?? system(.semibold)
        }
    }

    private static func attributed(
        _ text: String, caption: StickerCaption, size: CGFloat, visible: Int?, pass: Pass, shadow: NSShadow? = nil
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(caption.preset, size: size, downloaded: caption.downloadedFont), .paragraphStyle: paragraph
        ]
        // Slant with an attribute: Chinese, Japanese and Korean have no italic faces.
        if caption.preset == .comic { attributes[.obliqueness] = 0.25 }
        switch pass {
        case .fill(let color):
            attributes[.foregroundColor] = color
        case .stroke(let color, let width):
            // A positive width strokes only; it is centred on the outline, so double it.
            attributes[.strokeColor] = color
            attributes[.foregroundColor] = color
            attributes[.strokeWidth] = width * 2 / size * 100
        }
        if let shadow { attributes[.shadow] = shadow }
        let result = NSMutableAttributedString(string: text, attributes: attributes)
        if let visible, visible < text.count {
            // Hidden characters keep their space, so the layout does not shift while typing.
            let start = text.index(text.startIndex, offsetBy: visible)
            let range = NSRange(start..<text.endIndex, in: text)
            result.addAttributes([.foregroundColor: UIColor.clear, .strokeColor: UIColor.clear], range: range)
            result.removeAttribute(.shadow, range: range)
        }
        return result
    }

    private static func color(_ rgb: StickerRGB) -> UIColor {
        UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    private static func shade(_ rgb: StickerRGB, _ factor: Double) -> UIColor {
        color(StickerRGB(red: rgb.red * factor, green: rgb.green * factor, blue: rgb.blue * factor))
    }

    private static func shadow(_ color: UIColor, blur: CGFloat, y: CGFloat) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = color
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = CGSize(width: 0, height: y)
        return shadow
    }

    /// Top and bottom of the pop-art gradient for each swatch.
    private static func gradient(_ fill: StickerRGB) -> [UIColor] {
        let pairs: [UInt32: (UInt32, UInt32)] = [
            0xFFFFFF: (0xBDEBFF, 0x2F9BEF), 0x111111: (0x5A5A6E, 0x000000), 0xFF4D6D: (0xFF9A3D, 0xF0146E),
            0xFFD60A: (0xFFF36B, 0xFF8A00), 0x2F80ED: (0x35D0FF, 0x5B2DE0), 0x34C759: (0xB6F04C, 0x008F5A)
        ]
        let (top, bottom) = pairs[fill.hex] ?? (fill.hex, 0x222222)
        return [color(StickerRGB(hex: top)), color(StickerRGB(hex: bottom))]
    }

    private func makeSprite(visible: Int) -> UIImage {
        let size = CGSize(width: textSize.width + Self.margin * 2, height: textSize.height + Self.margin * 2)
        let format = UIGraphicsImageRendererFormat()
        // Extra resolution so that the pulse animation does not blur.
        format.scale = scale * (caption.animation == .pulse ? 1 + CaptionMotion.pulseAmount : 1)
        format.opaque = false
        format.preferredRange = .standard
        let frame = CGRect(x: Self.margin, y: Self.margin, width: textSize.width, height: textSize.height)
        let fill = caption.color
        let main = Self.color(fill)

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            func draw(_ pass: Pass, x: CGFloat = 0, y: CGFloat = 0, shadow: NSShadow? = nil) {
                Self.attributed(text, caption: caption, size: pointSize, visible: visible, pass: pass, shadow: shadow)
                    .draw(with: frame.offsetBy(dx: x, dy: y), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
            let black = Self.color(.black)
            switch caption.preset {
            case .cute:
                // Thick white rim; light fills get a thin pink line inside so they stay readable.
                draw(.stroke(.white, 8), shadow: Self.shadow(UIColor.black.withAlphaComponent(0.45), blur: 6, y: 4))
                draw(.stroke(.white, 8))
                if fill.isLight {
                    draw(.stroke(Self.color(StickerRGB(hex: fill == .white ? 0xD6336C : 0x8A4B00)), 3.5))
                }
                draw(.fill(main))
            case .comic:
                draw(.stroke(fill == .black ? .white : black, 8))
                draw(.fill(main))
            case .pop:
                draw(.stroke(black, 9))
                draw(.stroke(.white, 5))
                let cg = context.cgContext
                cg.beginTransparencyLayer(auxiliaryInfo: nil)
                draw(.fill(black))
                cg.setBlendMode(.sourceIn)
                let colors = Self.gradient(fill).map(\.cgColor) as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil) {
                    cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: frame.minY + frame.height * 0.15),
                                          end: CGPoint(x: 0, y: frame.maxY - frame.height * 0.15),
                                          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                cg.endTransparencyLayer()
            case .threeD:
                // Stacked copies make the side faces; a rim keeps the front face readable.
                let side = fill == .black ? Self.color(StickerRGB(hex: 0x8A8A99))
                    : fill == .white ? Self.color(StickerRGB(hex: 0x6C6C80)) : Self.shade(fill, 0.45)
                draw(.stroke(black, 2), x: 6, y: 6)
                for depth in stride(from: CGFloat(6), through: 1, by: -1) {
                    draw(.fill(side), x: depth, y: depth)
                }
                draw(.stroke(fill == .black ? .white : black, 2))
                draw(.fill(main))
            case .minimal:
                let glow = fill.isLight ? UIColor.black.withAlphaComponent(0.8) : UIColor.white.withAlphaComponent(0.95)
                draw(.fill(main), shadow: Self.shadow(glow, blur: 8, y: fill.isLight ? 3 : 0))
                if !fill.isLight { draw(.fill(main), shadow: Self.shadow(glow, blur: 4, y: 0)) }
            case .kaiti, .yuanti, .wawati, .hanzipen, .hannotate, .xingkai:
                let edge = fill.isLight ? black : .white
                draw(.stroke(edge, 5), shadow: Self.shadow(UIColor.black.withAlphaComponent(0.4), blur: 4, y: 3))
                draw(.fill(main))
            }
        }
    }
}
