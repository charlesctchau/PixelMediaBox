import Foundation

// MARK: - Animated WebP (RIFF + VP8X + ANIM + ANMF) with lossless VP8L frames

enum AnimatedWebPEncoder {
    /// Frames are compressed in parallel, then wrapped in the container.
    static func encode(frames: [PlannedFrame], canvasWidth: Int, canvasHeight: Int) -> Data {
        var payloads = [Data](repeating: Data(), count: frames.count)
        payloads.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let base = out.baseAddress!
            DispatchQueue.concurrentPerform(iterations: frames.count) { i in
                let f = frames[i]
                base[i] = VP8LEncoder.encode(pixels: f.pixels, width: f.width, height: f.height)
            }
        }

        var body = Data("WEBP".utf8)

        var vp8x = Data([0x12, 0, 0, 0]) // flags: alpha + animation
        vp8x.appendUInt24(canvasWidth - 1)
        vp8x.appendUInt24(canvasHeight - 1)
        body.appendChunk("VP8X", vp8x)

        body.appendChunk("ANIM", Data([0, 0, 0, 0, 0, 0])) // transparent background, loop forever

        for (frame, payload) in zip(frames, payloads) {
            var anmf = Data()
            anmf.appendUInt24(frame.x / 2)
            anmf.appendUInt24(frame.y / 2)
            anmf.appendUInt24(frame.width - 1)
            anmf.appendUInt24(frame.height - 1)
            anmf.appendUInt24(frame.durationMS)
            anmf.append(frame.blendsOver ? 0x00 : 0x02) // bit 1 = do not blend; dispose = none
            anmf.appendChunk("VP8L", payload)
            body.appendChunk("ANMF", anmf)
        }

        var file = Data("RIFF".utf8)
        file.appendUInt32LE(body.count)
        file.append(body)
        return file
    }
}

private extension Data {
    mutating func appendUInt24(_ v: Int) {
        append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff)])
    }

    mutating func appendUInt32LE(_ v: Int) {
        appendUInt24(v)
        append(UInt8((v >> 24) & 0xff))
    }

    mutating func appendChunk(_ tag: String, _ payload: Data) {
        append(contentsOf: tag.utf8)
        appendUInt32LE(payload.count)
        append(payload)
        if payload.count % 2 == 1 { append(0) }
    }
}

// MARK: - VP8L lossless bitstream

/// Uses a color-indexing transform when a frame has at most 256 colors, otherwise subtract-green.
/// Pixels are compressed with LZ77 and a single group of Huffman codes.
enum VP8LEncoder {
    static func encode(pixels: [UInt32], width: Int, height: Int) -> Data {
        var w = BitWriter()
        w.write(0x2f, 8)
        w.write(width - 1, 14)
        w.write(height - 1, 14)
        w.write(1, 1) // alpha is used
        w.write(0, 3) // version

        var colors = Set<UInt32>()
        for p in pixels {
            colors.insert(p)
            if colors.count > 256 { break }
        }

        if colors.count <= 256 {
            let palette = colors.sorted()
            w.write(1, 1)
            w.write(3, 2) // color indexing transform
            w.write(palette.count - 1, 8)
            var deltas = palette
            for i in stride(from: palette.count - 1, to: 0, by: -1) {
                deltas[i] = subtractPerChannel(palette[i], palette[i - 1])
            }
            writeImage(deltas, width: palette.count, isMain: false, into: &w)
            w.write(0, 1) // no more transforms

            // Small palettes pack several indices into one green byte.
            let widthBits = palette.count <= 2 ? 3 : palette.count <= 4 ? 2 : palette.count <= 16 ? 1 : 0
            let perPixel = 1 << widthBits
            let bitsPerIndex = 8 >> widthBits
            let packedWidth = (width + perPixel - 1) >> widthBits
            var lookup = [UInt32: UInt32](minimumCapacity: palette.count)
            for (i, color) in palette.enumerated() { lookup[color] = UInt32(i) }
            var packed = [UInt32](repeating: 0xff00_0000, count: packedWidth * height)
            var lastColor = pixels[0], lastIndex = lookup[pixels[0]]!
            for y in 0..<height {
                for x in 0..<width {
                    let color = pixels[y * width + x]
                    if color != lastColor {
                        lastColor = color
                        lastIndex = lookup[color]!
                    }
                    packed[y * packedWidth + (x >> widthBits)] |= lastIndex << (8 + (x & (perPixel - 1)) * bitsPerIndex)
                }
            }
            writeImage(packed, width: packedWidth, isMain: true, into: &w)
        } else {
            w.write(1, 1)
            w.write(2, 2) // subtract green transform
            w.write(0, 1)
            let transformed = pixels.map { p -> UInt32 in
                let g = (p >> 8) & 0xff
                let r = (((p >> 16) & 0xff) &+ 256 &- g) & 0xff
                let b = ((p & 0xff) &+ 256 &- g) & 0xff
                return (p & 0xff00_ff00) | r << 16 | b
            }
            writeImage(transformed, width: width, isMain: true, into: &w)
        }
        return w.finish()
    }

    private static func subtractPerChannel(_ a: UInt32, _ b: UInt32) -> UInt32 {
        var out: UInt32 = 0
        for shift: UInt32 in [0, 8, 16, 24] {
            out |= ((((a >> shift) & 0xff) &+ 256 &- ((b >> shift) & 0xff)) & 0xff) << shift
        }
        return out
    }

    private struct Token {
        let value: UInt32   // literal ARGB, or distance for a copy
        let length: Int32   // 0 = literal
    }

    private static func tokenize(_ pixels: [UInt32], width: Int) -> [Token] {
        let n = pixels.count
        let hashBits = 16
        var head = [Int32](repeating: -1, count: 1 << hashBits)
        var chain = [Int32](repeating: -1, count: n)
        var tokens: [Token] = []
        tokens.reserveCapacity(n / 4)

        pixels.withUnsafeBufferPointer { px in
            func hash(_ i: Int) -> Int {
                let a = px[i] &* 0x1e35_a7bd
                let b = px[i + 1] &* 0x9e37_79b1
                let c = px[i + 2] &* 0x85eb_ca6b
                return Int((a ^ b ^ c) >> (32 - hashBits))
            }
            func insert(_ i: Int) {
                guard i + 2 < n else { return }
                let h = hash(i)
                chain[i] = head[h]
                head[h] = Int32(i)
            }
            var i = 0
            while i < n {
                let limit = min(4096, n - i)
                var best = 0, bestDistance = 0
                func consider(_ j: Int) {
                    guard j >= 0, best < limit, px[j + best] == px[i + best] else { return }
                    var len = 0
                    while len < limit && px[j + len] == px[i + len] { len += 1 }
                    if len > best { best = len; bestDistance = i - j }
                }
                consider(i - 1)
                consider(i - width)
                if i + 2 < n {
                    var candidate = Int(head[hash(i)])
                    var depth = 0
                    while candidate >= 0 && depth < 24 && best < limit && i - candidate < 1_000_000 {
                        consider(candidate)
                        candidate = Int(chain[candidate])
                        depth += 1
                    }
                }
                if best >= 3 {
                    tokens.append(Token(value: UInt32(bestDistance), length: Int32(best)))
                    for k in i..<(i + best) { insert(k) }
                    i += best
                } else {
                    tokens.append(Token(value: px[i], length: 0))
                    insert(i)
                    i += 1
                }
            }
        }
        return tokens
    }

    /// Splits a length or distance (>= 1) into a prefix symbol and extra bits.
    private static func prefix(_ value: Int) -> (symbol: Int, extraBits: Int, extra: Int) {
        if value <= 4 { return (value - 1, 0, 0) }
        let v = value - 1
        let highest = Int.bitWidth - 1 - v.leadingZeroBitCount
        let second = (v >> (highest - 1)) & 1
        return (2 * highest + second, highest - 1, v & ((1 << (highest - 1)) - 1))
    }

    private static func writeImage(_ pixels: [UInt32], width: Int, isMain: Bool, into w: inout BitWriter) {
        w.write(0, 1) // no color cache
        if isMain { w.write(0, 1) } // single Huffman group

        let tokens = tokenize(pixels, width: width)
        var green = [Int](repeating: 0, count: 256 + 24)
        var red = [Int](repeating: 0, count: 256)
        var blue = red, alpha = red
        var distance = [Int](repeating: 0, count: 40)

        // Distance codes 1 and 2 mean "pixel above" and "pixel to the left"; others are offset by 120.
        func distanceCode(_ d: Int) -> Int { d == width ? 1 : d == 1 ? 2 : d + 120 }

        for t in tokens {
            if t.length == 0 {
                green[Int((t.value >> 8) & 0xff)] += 1
                red[Int((t.value >> 16) & 0xff)] += 1
                blue[Int(t.value & 0xff)] += 1
                alpha[Int(t.value >> 24)] += 1
            } else {
                green[256 + prefix(Int(t.length)).symbol] += 1
                distance[prefix(distanceCode(Int(t.value))).symbol] += 1
            }
        }

        let g = Huffman.write(green, into: &w)
        let r = Huffman.write(red, into: &w)
        let b = Huffman.write(blue, into: &w)
        let a = Huffman.write(alpha, into: &w)
        let d = Huffman.write(distance, into: &w)

        for t in tokens {
            if t.length == 0 {
                g.emit(Int((t.value >> 8) & 0xff), into: &w)
                r.emit(Int((t.value >> 16) & 0xff), into: &w)
                b.emit(Int(t.value & 0xff), into: &w)
                a.emit(Int(t.value >> 24), into: &w)
            } else {
                let len = prefix(Int(t.length))
                g.emit(256 + len.symbol, into: &w)
                w.write(len.extra, len.extraBits)
                let dist = prefix(distanceCode(Int(t.value)))
                d.emit(dist.symbol, into: &w)
                w.write(dist.extra, dist.extraBits)
            }
        }
    }
}

// MARK: - Bit writer (least significant bit first)

private struct BitWriter {
    private var data = Data()
    private var pending: UInt64 = 0
    private var count = 0

    mutating func write(_ value: Int, _ bits: Int) {
        guard bits > 0 else { return }
        pending |= UInt64(value) << count
        count += bits
        while count >= 8 {
            data.append(UInt8(truncatingIfNeeded: pending))
            pending >>= 8
            count -= 8
        }
    }

    mutating func finish() -> Data {
        if count > 0 { data.append(UInt8(truncatingIfNeeded: pending)) }
        pending = 0
        count = 0
        return data
    }
}

// MARK: - Canonical Huffman codes

private struct Huffman {
    var codes: [Int]
    var lengths: [Int]

    func emit(_ symbol: Int, into w: inout BitWriter) {
        w.write(codes[symbol], lengths[symbol])
    }

    /// Builds a code for the histogram, writes its description and returns it for emitting symbols.
    static func write(_ histogram: [Int], into w: inout BitWriter) -> Huffman {
        var freq = histogram
        var used = freq.indices.filter { freq[$0] > 0 }
        if used.isEmpty { used = [0] }

        // "Simple" form: one or two symbols below 256.
        if used.count <= 2 && used.allSatisfy({ $0 < 256 }) {
            var lengths = [Int](repeating: 0, count: freq.count)
            w.write(1, 1)
            w.write(used.count - 1, 1)
            if used[0] <= 1 {
                w.write(0, 1)
                w.write(used[0], 1)
            } else {
                w.write(1, 1)
                w.write(used[0], 8)
            }
            if used.count == 2 {
                w.write(used[1], 8)
                lengths[used[0]] = 1
                lengths[used[1]] = 1
            }
            return Huffman(codes: canonicalCodes(lengths), lengths: lengths)
        }

        if used.count == 1 { freq[0] = 1 } // a complete tree needs two symbols
        let lengths = codeLengths(freq, limit: 15)

        // Run-length encode the code lengths (16 = repeat previous, 17 / 18 = zeros).
        var runs: [(symbol: Int, extraBits: Int, extra: Int)] = []
        var i = 0
        while i < lengths.count {
            let value = lengths[i]
            var run = 1
            while i + run < lengths.count && lengths[i + run] == value { run += 1 }
            i += run
            if value == 0 {
                while run >= 11 {
                    let n = min(run, 138)
                    runs.append((18, 7, n - 11))
                    run -= n
                }
                if run >= 3 {
                    runs.append((17, 3, run - 3))
                    run = 0
                }
            } else {
                runs.append((value, 0, 0))
                run -= 1
                while run >= 3 {
                    let n = min(run, 6)
                    runs.append((16, 2, n - 3))
                    run -= n
                }
            }
            for _ in 0..<run { runs.append((value, 0, 0)) }
        }

        var runFreq = [Int](repeating: 0, count: 19)
        for r in runs { runFreq[r.symbol] += 1 }
        if runFreq.filter({ $0 > 0 }).count == 1 {
            runFreq[runFreq[0] > 0 ? 1 : 0] = 1
        }
        let runLengths = codeLengths(runFreq, limit: 7)
        let runCode = Huffman(codes: canonicalCodes(runLengths), lengths: runLengths)

        let order = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
        var count = order.count
        while count > 4 && runLengths[order[count - 1]] == 0 { count -= 1 }
        w.write(0, 1)
        w.write(count - 4, 4)
        for k in 0..<count { w.write(runLengths[order[k]], 3) }
        w.write(0, 1) // code lengths cover the whole alphabet
        for r in runs {
            runCode.emit(r.symbol, into: &w)
            w.write(r.extra, r.extraBits)
        }
        return Huffman(codes: canonicalCodes(lengths), lengths: lengths)
    }

    /// Huffman code lengths capped at `limit`, flattening rare symbols until the tree fits.
    private static func codeLengths(_ freq: [Int], limit: Int) -> [Int] {
        var minimum = 1
        while true {
            let leaves = freq.indices.filter { freq[$0] > 0 }
                .map { (weight: max(freq[$0], minimum), symbol: $0) }
                .sorted { ($0.weight, $0.symbol) < ($1.weight, $1.symbol) }
            let n = leaves.count
            var weight = leaves.map(\.weight)
            var parent = [Int](repeating: -1, count: 2 * n - 1)
            var leaf = 0, inner = n
            while weight.count < 2 * n - 1 {
                var picked: [Int] = []
                for _ in 0..<2 {
                    if leaf < n && (inner >= weight.count || weight[leaf] <= weight[inner]) {
                        picked.append(leaf)
                        leaf += 1
                    } else {
                        picked.append(inner)
                        inner += 1
                    }
                }
                parent[picked[0]] = weight.count
                parent[picked[1]] = weight.count
                weight.append(weight[picked[0]] + weight[picked[1]])
            }
            var lengths = [Int](repeating: 0, count: freq.count)
            var deepest = 0
            for (i, item) in leaves.enumerated() {
                var node = i, depth = 0
                while parent[node] >= 0 {
                    node = parent[node]
                    depth += 1
                }
                lengths[item.symbol] = depth
                deepest = max(deepest, depth)
            }
            if deepest <= limit { return lengths }
            minimum *= 2
        }
    }

    /// Canonical codes, bit-reversed because the stream is read least significant bit first.
    private static func canonicalCodes(_ lengths: [Int]) -> [Int] {
        var countPerLength = [Int](repeating: 0, count: 16)
        for l in lengths where l > 0 { countPerLength[l] += 1 }
        var next = [Int](repeating: 0, count: 16)
        var code = 0
        for bits in 1..<16 {
            code = (code + countPerLength[bits - 1]) << 1
            next[bits] = code
        }
        var codes = [Int](repeating: 0, count: lengths.count)
        for (symbol, l) in lengths.enumerated() where l > 0 {
            var value = next[l]
            next[l] += 1
            var reversed = 0
            for _ in 0..<l {
                reversed = reversed << 1 | value & 1
                value >>= 1
            }
            codes[symbol] = reversed
        }
        return codes
    }
}
