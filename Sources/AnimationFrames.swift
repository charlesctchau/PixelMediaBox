import CoreGraphics
import Foundation

// MARK: - Pixel frames and inter-frame planning shared by the WebP and APNG encoders

/// One full canvas of straight (non-premultiplied) pixels packed as 0xAARRGGBB.
struct PixelFrame: Sendable {
    let width: Int
    let height: Int
    var pixels: [UInt32]

    init(width: Int, height: Int, pixels: [UInt32]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init?(cgImage: CGImage) {
        let w = cgImage.width, h = cgImage.height
        var buffer = [UInt32](repeating: 0, count: w * h)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        for i in buffer.indices {
            let p = buffer[i]
            let a = p >> 24
            if a == 0 {
                buffer[i] = 0
            } else if a < 255 {
                let r = min(255, (((p >> 16) & 0xff) * 255 + a / 2) / a)
                let g = min(255, (((p >> 8) & 0xff) * 255 + a / 2) / a)
                let b = min(255, ((p & 0xff) * 255 + a / 2) / a)
                buffer[i] = a << 24 | r << 16 | g << 8 | b
            }
        }
        self.init(width: w, height: h, pixels: buffer)
    }
}

/// The part of a frame that has to be stored, relative to the previous canvas.
struct PlannedFrame: Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    var durationMS: Int
    /// true: draw over the previous canvas (unchanged pixels are transparent). false: replace the rectangle.
    let blendsOver: Bool
    let pixels: [UInt32]
}

enum FramePlanner {
    /// Crops every frame to its changed rectangle and merges identical neighbours.
    /// Offsets are even because WebP stores them divided by two. At least two frames are kept.
    static func plan(frames: [PixelFrame], durationsMS: [Int]) -> [PlannedFrame] {
        guard let first = frames.first else { return [] }
        let w = first.width, h = first.height
        var planned = [PlannedFrame(x: 0, y: 0, width: w, height: h, durationMS: durationsMS[0],
                                    blendsOver: false, pixels: first.pixels)]
        for i in 1..<max(1, frames.count) {
            let previous = frames[i - 1].pixels, current = frames[i].pixels
            var minX = w, minY = h, maxX = -1, maxY = -1
            for y in 0..<h {
                for x in 0..<w where previous[y * w + x] != current[y * w + x] {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = y
                }
            }
            if maxX < 0 {
                // Identical frame: extend the previous one.
                planned[planned.count - 1].durationMS += durationsMS[i]
                continue
            }
            minX &= ~1
            minY &= ~1
            let rw = maxX - minX + 1, rh = maxY - minY + 1
            var replace = [UInt32](repeating: 0, count: rw * rh)
            var over = replace
            var canBlend = true
            for y in 0..<rh {
                for x in 0..<rw {
                    let index = (minY + y) * w + minX + x
                    let p = current[index]
                    replace[y * rw + x] = p
                    if p != previous[index] {
                        if p >> 24 == 255 { over[y * rw + x] = p } else { canBlend = false }
                    }
                }
            }
            planned.append(PlannedFrame(x: minX, y: minY, width: rw, height: rh, durationMS: durationsMS[i],
                                        blendsOver: canBlend, pixels: canBlend ? over : replace))
        }
        // A clip with no motion still has to be an animation: repeat one pixel.
        if planned.count == 1 {
            let half = max(8, planned[0].durationMS / 2)
            planned[0].durationMS = half
            planned.append(PlannedFrame(x: 0, y: 0, width: 1, height: 1, durationMS: half,
                                        blendsOver: false, pixels: [first.pixels[0]]))
        }
        return planned
    }
}
