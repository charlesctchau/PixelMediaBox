import Foundation
import zlib

// MARK: - APNG with changed-rectangle frames (indexed color when the animation has <= 256 colors)

enum APNGEncoder {
    static func encode(frames: [PlannedFrame], canvasWidth: Int, canvasHeight: Int) -> Data {
        var colors = Set<UInt32>()
        var indexed = true
        scan: for f in frames {
            var last: UInt32?
            for p in f.pixels where p != last {
                last = p
                colors.insert(p)
                if colors.count > 256 {
                    indexed = false
                    break scan
                }
            }
        }
        let palette = indexed ? colors.sorted() : []
        var lookup: [UInt32: UInt8] = [:]
        for (i, c) in palette.enumerated() { lookup[c] = UInt8(i) }

        var out = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        var ihdr = Data()
        ihdr.appendBE32(canvasWidth)
        ihdr.appendBE32(canvasHeight)
        ihdr.append(contentsOf: [8, indexed ? 3 : 6, 0, 0, 0])
        out.appendPNGChunk("IHDR", ihdr)
        if indexed {
            out.appendPNGChunk("PLTE", Data(palette.flatMap { [UInt8(($0 >> 16) & 0xff), UInt8(($0 >> 8) & 0xff), UInt8($0 & 0xff)] }))
            out.appendPNGChunk("tRNS", Data(palette.map { UInt8($0 >> 24) }))
        }
        var actl = Data()
        actl.appendBE32(frames.count)
        actl.appendBE32(0) // loop forever
        out.appendPNGChunk("acTL", actl)

        var sequence = 0
        for (i, f) in frames.enumerated() {
            var fctl = Data()
            fctl.appendBE32(sequence)
            sequence += 1
            fctl.appendBE32(f.width)
            fctl.appendBE32(f.height)
            fctl.appendBE32(f.x)
            fctl.appendBE32(f.y)
            fctl.appendBE16(f.durationMS)
            fctl.appendBE16(1000)
            fctl.append(contentsOf: [0, f.blendsOver ? 1 : 0]) // dispose none
            out.appendPNGChunk("fcTL", fctl)

            // Scanlines: filter 0 for indexed data, "Up" filter for truecolor.
            let stride = f.width * (indexed ? 1 : 4)
            var raw = [UInt8]()
            raw.reserveCapacity((stride + 1) * f.height)
            var above = [UInt8](repeating: 0, count: stride)
            var row = above
            for y in 0..<f.height {
                for x in 0..<f.width {
                    let p = f.pixels[y * f.width + x]
                    if indexed {
                        row[x] = lookup[p]!
                    } else {
                        row[x * 4] = UInt8((p >> 16) & 0xff)
                        row[x * 4 + 1] = UInt8((p >> 8) & 0xff)
                        row[x * 4 + 2] = UInt8(p & 0xff)
                        row[x * 4 + 3] = UInt8(p >> 24)
                    }
                }
                if indexed {
                    raw.append(0)
                    raw.append(contentsOf: row)
                } else {
                    raw.append(2)
                    for k in 0..<stride { raw.append(row[k] &- above[k]) }
                    above = row
                }
            }

            let compressed = deflate(raw)
            if i == 0 {
                out.appendPNGChunk("IDAT", compressed)
            } else {
                var fdat = Data()
                fdat.appendBE32(sequence)
                sequence += 1
                fdat.append(compressed)
                out.appendPNGChunk("fdAT", fdat)
            }
        }
        out.appendPNGChunk("IEND", Data())
        return out
    }

    private static func deflate(_ input: [UInt8]) -> Data {
        var length = compressBound(uLong(input.count))
        var buffer = [UInt8](repeating: 0, count: Int(length))
        let status = compress2(&buffer, &length, input, uLong(input.count), Z_BEST_COMPRESSION)
        precondition(status == Z_OK, "zlib compression failed")
        return Data(buffer[0..<Int(length)])
    }
}

private extension Data {
    mutating func appendBE32(_ v: Int) {
        append(contentsOf: [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)])
    }

    mutating func appendBE16(_ v: Int) {
        append(contentsOf: [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)])
    }

    mutating func appendPNGChunk(_ type: String, _ payload: Data) {
        appendBE32(payload.count)
        var body = Data(type.utf8)
        body.append(payload)
        append(body)
        let crc = body.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(body.count)) }
        appendBE32(Int(crc))
    }
}
