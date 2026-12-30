import Foundation

// MARK: - Fit an animation into a byte budget: lower fps first, then fewer colors

struct FittedAnimation: Sendable {
    let data: Data
    let fps: Int
    /// nil = full color (lossless).
    let colors: Int?
    let frameCount: Int
}

enum StickerCompressor {
    static let maxBytes = 500 * 1024
    static let colorSteps = [256, 128, 64, 32, 16, 8]

    typealias Encoder = ([PlannedFrame], Int, Int) -> Data

    /// The order of attempts: requested fps, 12, 10, 8 in full color, then 8 fps with fewer colors.
    /// Long clips (boomerangs) that still do not fit drop to 6 and 5 fps as a last resort.
    static func ladder(fps: Int) -> [(fps: Int, colors: Int?)] {
        let rates = [fps] + [12, 10, 8].filter { $0 < fps }
        let lowest = rates[rates.count - 1]
        return rates.map { ($0, nil) } + colorSteps.map { (lowest, $0) } + [(6, 16), (5, 8)]
    }

    /// Returns nil when even the smallest step exceeds the budget. The canvas is never scaled down.
    static func fit(frames: [PixelFrame], sourceFPS: Int, limit: Int = maxBytes, encode: Encoder) throws -> FittedAnimation? {
        guard let first = frames.first else { return nil }
        let steps = ladder(fps: sourceFPS)
        for (index, step) in steps.enumerated() {
            try Task.checkCancellation()
            var (selected, durations) = resample(frames, from: sourceFPS, to: step.fps)
            if let colors = step.colors {
                selected = ColorQuantizer.quantize(selected, colors: colors)
            }
            let planned = FramePlanner.plan(frames: selected, durationsMS: durations)

            // Skip hopeless steps: a few sample frames already predict a size far over budget.
            if index < steps.count - 1 && planned.count > 6 {
                let picks = [1, planned.count / 3, planned.count * 2 / 3, planned.count - 1]
                let sample = picks.map { encode([planned[$0]], first.width, first.height).count }
                let estimate = sample.reduce(0, +) / sample.count * (planned.count - 1)
                if estimate > limit * 3 / 2 { continue }
            }
            let data = encode(planned, first.width, first.height)
            if data.count <= limit {
                return FittedAnimation(data: data, fps: step.fps, colors: step.colors, frameCount: planned.count)
            }
        }
        return nil
    }

    /// Picks the nearest source frames for a new rate while keeping the clip length (at most 10 s).
    static func resample(_ frames: [PixelFrame], from source: Int, to target: Int) -> ([PixelFrame], [Int]) {
        let seconds = min(10, Double(frames.count) / Double(source))
        let count = max(2, Int((seconds * Double(target)).rounded()))
        var picked: [PixelFrame] = []
        var durations: [Int] = []
        var elapsed = 0
        for i in 0..<count {
            let index = Int((Double(i) * Double(source) / Double(target)).rounded())
            picked.append(frames[min(frames.count - 1, index)])
            let end = Int((seconds * 1000 * Double(i + 1) / Double(count)).rounded())
            durations.append(max(8, end - elapsed))
            elapsed = end
        }
        return (picked, durations)
    }
}

// MARK: - Global median-cut palette with temporal stabilization

enum ColorQuantizer {
    static func quantize(_ frames: [PixelFrame], colors: Int) -> [PixelFrame] {
        // Small frame-to-frame noise is held still so later frames compress to almost nothing.
        let threshold = colors >= 256 ? 6 : colors >= 64 ? 10 : colors >= 16 ? 16 : 22
        let stable = stabilize(frames, threshold: threshold)

        // Histogram on 5-5-5 bits of color and 4 bits of alpha; fully transparent is a separate entry.
        var histogram = [Int](repeating: 0, count: 1 << 19)
        for frame in stable {
            for p in frame.pixels where p >> 24 >= 8 { histogram[key(p)] += 1 }
        }
        var entries: [(channels: [Int], count: Int, key: Int)] = []
        for k in 0..<histogram.count where histogram[k] > 0 {
            entries.append((channels(k), histogram[k], k))
        }

        var boxes = [entries]
        while boxes.count < colors - 1 {
            var best = -1, bestScore = 0, bestChannel = 0
            for (i, box) in boxes.enumerated() where box.count > 1 {
                for c in 0..<4 {
                    var low = 255, high = 0, total = 0
                    for e in box {
                        low = min(low, e.channels[c])
                        high = max(high, e.channels[c])
                        total += e.count
                    }
                    let score = (high - low) * Int(Double(total).squareRoot())
                    if score > bestScore { best = i; bestScore = score; bestChannel = c }
                }
            }
            guard best >= 0 else { break }
            let sorted = boxes[best].sorted { $0.channels[bestChannel] < $1.channels[bestChannel] }
            let half = sorted.reduce(0) { $0 + $1.count } / 2
            var running = 0, cut = 0
            while cut < sorted.count - 1 && running < half {
                running += sorted[cut].count
                cut += 1
            }
            cut = max(1, cut)
            boxes[best] = Array(sorted[..<cut])
            boxes.append(Array(sorted[cut...]))
        }

        var mapping = [UInt32](repeating: 0, count: 1 << 19)
        for box in boxes where !box.isEmpty {
            var sum = [0, 0, 0, 0], total = 0
            for e in box {
                for c in 0..<4 { sum[c] += e.channels[c] * e.count }
                total += e.count
            }
            let v = sum.map { UInt32(($0 + total / 2) / total) }
            let color = v[3] << 24 | v[0] << 16 | v[1] << 8 | v[2]
            for e in box { mapping[e.key] = color }
        }

        return stable.map { frame in
            var out = frame
            for i in out.pixels.indices {
                let p = out.pixels[i]
                out.pixels[i] = p >> 24 < 8 ? 0 : mapping[key(p)]
            }
            return out
        }
    }

    private static func stabilize(_ frames: [PixelFrame], threshold: Int) -> [PixelFrame] {
        var out = frames
        for i in 1..<max(1, out.count) {
            let previous = out[i - 1].pixels
            for k in out[i].pixels.indices {
                let a = previous[k], b = out[i].pixels[k]
                if a != b && abs(Int(a >> 24) - Int(b >> 24)) <= threshold
                    && abs(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff)) <= threshold
                    && abs(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff)) <= threshold
                    && abs(Int(a & 0xff) - Int(b & 0xff)) <= threshold {
                    out[i].pixels[k] = a
                }
            }
        }
        return out
    }

    private static func key(_ p: UInt32) -> Int {
        Int(((p >> 28) << 15) | (((p >> 19) & 0x1f) << 10) | (((p >> 11) & 0x1f) << 5) | ((p >> 3) & 0x1f))
    }

    /// [r, g, b, a] at the center of a histogram bin, keeping 0 and 255 exact.
    private static func channels(_ k: Int) -> [Int] {
        func expand5(_ v: Int) -> Int { v << 3 | v >> 2 }
        return [expand5((k >> 10) & 0x1f), expand5((k >> 5) & 0x1f), expand5(k & 0x1f), ((k >> 15) & 0xf) * 17]
    }
}
