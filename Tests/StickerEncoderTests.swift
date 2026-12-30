import ImageIO
import XCTest
@testable import StickerCore

final class StickerEncoderTests: XCTestCase {
    private let side = 512

    /// A moving opaque disc with a half-transparent ring on a clear background.
    private func frames(count: Int, colorNoise: Bool) -> [PixelFrame] {
        var seed: UInt32 = 12345
        return (0..<count).map { n in
            var pixels = [UInt32](repeating: 0, count: side * side)
            let cx = 160 + n * 17, cy = 250
            for y in 0..<side {
                for x in 0..<side {
                    let d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
                    if d < 90 * 90 {
                        var color = UInt32(x & 0xff) << 16 | UInt32(y & 0xff) << 8 | 0x40
                        if colorNoise {
                            seed = seed &* 1_664_525 &+ 1_013_904_223
                            color ^= (seed >> 8) & 0x1f1f1f
                        }
                        pixels[y * side + x] = 0xff00_0000 | color
                    } else if d < 100 * 100 {
                        pixels[y * side + x] = 0x80ff_ffff
                    }
                }
            }
            return PixelFrame(width: side, height: side, pixels: pixels)
        }
    }

    private func decode(_ data: Data) throws -> [PixelFrame] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try (0..<CGImageSourceGetCount(source)).map { i in
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, i, nil), "frame \(i)")
            return try XCTUnwrap(PixelFrame(cgImage: image))
        }
    }

    /// Alpha must match exactly; color may differ by premultiplication rounding.
    private func assertEqual(_ decoded: [PixelFrame], _ expected: [PixelFrame], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(decoded.count, expected.count, "frame count", file: file, line: line)
        for (i, (a, b)) in zip(decoded, expected).enumerated() {
            var wrongAlpha = 0, wrongColor = 0
            for (p, q) in zip(a.pixels, b.pixels) {
                if p >> 24 != q >> 24 { wrongAlpha += 1 }
                for shift: UInt32 in [0, 8, 16] where abs(Int((p >> shift) & 0xff) - Int((q >> shift) & 0xff)) > 2 {
                    wrongColor += 1
                }
            }
            XCTAssertEqual(wrongAlpha, 0, "alpha, frame \(i)", file: file, line: line)
            XCTAssertEqual(wrongColor, 0, "color, frame \(i)", file: file, line: line)
        }
    }

    private func roundTrip(_ input: [PixelFrame], encode: StickerCompressor.Encoder) throws {
        let planned = FramePlanner.plan(frames: input, durationsMS: input.map { _ in 100 })
        assertEqual(try decode(encode(planned, side, side)), input)
    }

    private let webp: StickerCompressor.Encoder = { AnimatedWebPEncoder.encode(frames: $0, canvasWidth: $1, canvasHeight: $2) }
    private let apng: StickerCompressor.Encoder = { APNGEncoder.encode(frames: $0, canvasWidth: $1, canvasHeight: $2) }

    func testWebPLosslessFullColor() throws {
        try roundTrip(frames(count: 5, colorNoise: true), encode: webp)
    }

    func testWebPPalettes() throws {
        // Covers every index-bundling width of the color indexing transform.
        for colors in [2, 4, 16, 64, 256] {
            try roundTrip(ColorQuantizer.quantize(frames(count: 4, colorNoise: true), colors: colors), encode: webp)
        }
    }

    func testWebPOddSizesAndSingleColor() throws {
        for (w, h) in [(1, 1), (3, 5), (17, 2), (511, 3)] {
            let flat = PixelFrame(width: w, height: h, pixels: [UInt32](repeating: 0xff12_3456, count: w * h))
            let data = AnimatedWebPEncoder.encode(frames: FramePlanner.plan(frames: [flat, flat], durationsMS: [50, 50]),
                                                  canvasWidth: w, canvasHeight: h)
            let decoded = try decode(data)
            XCTAssertEqual(decoded.count, 2)
            assertEqual([decoded[0]], [flat])
        }
    }

    func testAPNGFullColorAndIndexed() throws {
        try roundTrip(frames(count: 4, colorNoise: true), encode: apng)
        try roundTrip(ColorQuantizer.quantize(frames(count: 4, colorNoise: true), colors: 64), encode: apng)
    }

    func testDurationsAndAlphaSurviveContainer() throws {
        let input = frames(count: 3, colorNoise: false)
        let data = webp(FramePlanner.plan(frames: input, durationsMS: [80, 120, 160]), side, side)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let delays = (0..<3).map { i -> Int in
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let dict = props?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
            return Int((((dict?[kCGImagePropertyWebPUnclampedDelayTime] as? Double) ?? 0) * 1000).rounded())
        }
        XCTAssertEqual(delays, [80, 120, 160])
    }

    func testLadderOrder() {
        let steps = StickerCompressor.ladder(fps: 15).map { "\($0.fps)/\($0.colors.map(String.init) ?? "full")" }
        XCTAssertEqual(steps, ["15/full", "12/full", "10/full", "8/full", "8/256", "8/128", "8/64", "8/32", "8/16", "8/8", "6/16", "5/8"])
    }

    func testFitStaysUnderLimit() throws {
        let input = frames(count: 24, colorNoise: true)
        for encode in [webp, apng] {
            let fitted = try XCTUnwrap(StickerCompressor.fit(frames: input, sourceFPS: 12, encode: encode))
            XCTAssertLessThanOrEqual(fitted.data.count, StickerCompressor.maxBytes)
            XCTAssertEqual(try decode(fitted.data).count, fitted.frameCount)
            print("fit: \(fitted.data.count) B, \(fitted.fps) fps, colors \(fitted.colors ?? 0)")
        }
    }

    func testFitReportsFailureInsteadOfDownscaling() throws {
        XCTAssertNil(try StickerCompressor.fit(frames: frames(count: 4, colorNoise: true), sourceFPS: 8, limit: 200, encode: webp))
    }

    func testAlphaBoundsAreTopLeftBased() throws {
        var pixels = [UInt32](repeating: 0, count: 300 * 200)
        for y in 20..<60 { for x in 200..<260 { pixels[y * 300 + x] = 0xffff_ffff } }
        let data = AnimatedWebPEncoder.encode(
            frames: FramePlanner.plan(frames: [PixelFrame(width: 300, height: 200, pixels: pixels)], durationsMS: [100]),
            canvasWidth: 300, canvasHeight: 200)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let box = try XCTUnwrap(StickerLayout.alphaBounds(image))
        XCTAssertEqual(box.minX, 200, accuracy: 2)
        XCTAssertEqual(box.minY, 20, accuracy: 2)
        XCTAssertEqual(box.width, 60, accuracy: 3)
        XCTAssertEqual(box.height, 40, accuracy: 3)
    }

    func testSubjectFillsAboutNinetyPercent() {
        let source = CGSize(width: 1280, height: 720)
        let subject = CGRect(x: 100, y: 200, width: 150, height: 300)
        let crop = StickerLayout.cropSquare(subject: subject, source: source)
        XCTAssertEqual(crop.width, crop.height)
        XCTAssertTrue(crop.contains(subject))
        XCTAssertGreaterThanOrEqual(crop.minX, 0)
        for hasCaption in [false, true] {
            let area = StickerLayout.subjectArea(hasCaption: hasCaption, captionOnTop: false)
            let rect = StickerLayout.imageRect(source: source, crop: crop, area: area)
            let scale = rect.width / source.width
            XCTAssertEqual(subject.height * scale / area.height, 0.89, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(rect.minY + subject.minY * scale, area.minY)
            XCTAssertLessThanOrEqual(rect.minY + subject.maxY * scale, area.maxY)
        }
        XCTAssertLessThanOrEqual(StickerLayout.subjectArea(hasCaption: true, captionOnTop: false).maxY,
                                 StickerLayout.captionBand(onTop: false).minY)
    }

    func testSubjectWiderThanSourceKeepsPadding() {
        let source = CGSize(width: 720, height: 1280)
        let subject = CGRect(x: 0, y: 400, width: 720, height: 300)
        let crop = StickerLayout.cropSquare(subject: subject, source: source)
        XCTAssertEqual(crop.midX, 360, accuracy: 0.01)
        let rect = StickerLayout.imageRect(source: source, crop: crop, area: StickerLayout.subjectArea(hasCaption: false, captionOnTop: false))
        XCTAssertEqual(rect.width, 512 / 1.12, accuracy: 0.5)
    }
}
