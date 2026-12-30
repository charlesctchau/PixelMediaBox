import CoreGraphics
import Foundation

// MARK: - Sticker geometry (pixel coordinates, origin at the top left)

enum StickerLayout {
    static let canvas: CGFloat = 512
    static let padding: CGFloat = 0.06
    static let captionShare: CGFloat = 0.18

    /// Bounding box of pixels whose alpha is above `threshold`, or nil for an empty image.
    static func alphaBounds(_ image: CGImage, threshold: CGFloat = 0.1) -> CGRect? {
        // Scan a reduced copy: accurate to a few source pixels and fast enough for every frame.
        let scale = min(1, 384 / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        var alpha = [UInt8](repeating: 0, count: w * h)
        let drawn = alpha.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let limit = UInt8(threshold * 255)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] > limit {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        let sx = CGFloat(image.width) / CGFloat(w), sy = CGFloat(image.height) / CGFloat(h)
        return CGRect(x: CGFloat(minX) * sx, y: CGFloat(minY) * sy,
                      width: CGFloat(maxX - minX + 1) * sx, height: CGFloat(maxY - minY + 1) * sy)
    }

    /// The subject box plus padding, squared. It is moved inside the source where it fits; a side longer
    /// than the source stays centered on it, and the part outside the source is simply transparent.
    static func cropSquare(subject: CGRect, source: CGSize) -> CGRect {
        let side = max(subject.width, subject.height) * (1 + padding * 2)
        func origin(_ middle: CGFloat, _ limit: CGFloat) -> CGFloat {
            side <= limit ? min(max(0, middle - side / 2), limit - side) : (limit - side) / 2
        }
        return CGRect(x: origin(subject.midX, source.width), y: origin(subject.midY, source.height), width: side, height: side)
    }

    /// Where the subject goes: the whole canvas, or what is left beside the caption band.
    static func subjectArea(hasCaption: Bool, captionOnTop: Bool) -> CGRect {
        let band = hasCaption ? (canvas * captionShare).rounded() : 0
        return CGRect(x: 0, y: captionOnTop ? band : 0, width: canvas, height: canvas - band)
    }

    static func captionBand(onTop: Bool) -> CGRect {
        let band = (canvas * captionShare).rounded()
        return CGRect(x: 0, y: onTop ? 0 : canvas - band, width: canvas, height: band)
    }

    /// Where to draw the whole source image so that `crop` (or, without one, the full frame) fills `area`.
    static func imageRect(source: CGSize, crop: CGRect?, area: CGRect) -> CGRect {
        let box = crop ?? CGRect(origin: .zero, size: source)
        let target = crop == nil ? area.insetBy(dx: 8, dy: 8) : area
        let scale = min(target.width / max(1, box.width), target.height / max(1, box.height))
        let x = target.midX - box.midX * scale, y = target.midY - box.midY * scale
        return CGRect(x: x, y: y, width: source.width * scale, height: source.height * scale)
    }
}
