import CoreGraphics
import Foundation

// MARK: - Object selection across frames, and on-screen text boxes (pure logic)

/// A small map of instance labels (0 = background), row 0 at the top.
struct LabelGrid: Hashable, Sendable {
    static let side = 256

    let width: Int
    let height: Int
    let labels: [UInt8]

    init(width: Int, height: Int, labels: [UInt8]) {
        precondition(labels.count == width * height)
        self.width = width
        self.height = height
        self.labels = labels
    }

    var instances: [UInt8] { areas.keys.sorted() }

    var areas: [UInt8: Int] {
        var counts = [Int](repeating: 0, count: 256)
        for label in labels where label != 0 { counts[Int(label)] += 1 }
        var result: [UInt8: Int] = [:]
        for label in 1..<256 where counts[label] > 0 { result[UInt8(label)] = counts[label] }
        return result
    }

    var largest: UInt8? {
        areas.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    }

    /// The label at a point given in 0...1 coordinates, looking a little around it for near misses.
    func label(atX x: CGFloat, y: CGFloat, tolerance: Int = 8) -> UInt8? {
        let cx = min(width - 1, max(0, Int(x * CGFloat(width))))
        let cy = min(height - 1, max(0, Int(y * CGFloat(height))))
        var best: (label: UInt8, distance: Int)?
        for dy in -tolerance...tolerance {
            for dx in -tolerance...tolerance {
                let px = cx + dx, py = cy + dy
                guard px >= 0, py >= 0, px < width, py < height, labels[py * width + px] != 0 else { continue }
                let distance = dx * dx + dy * dy
                if best == nil || distance < best!.distance { best = (labels[py * width + px], distance) }
            }
        }
        return best?.label
    }

    func center(of label: UInt8) -> CGPoint {
        var x = 0, y = 0, n = 0
        for i in labels.indices where labels[i] == label {
            x += i % width
            y += i / width
            n += 1
        }
        guard n > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: (CGFloat(x) / CGFloat(n) + 0.5) / CGFloat(width), y: (CGFloat(y) / CGFloat(n) + 0.5) / CGFloat(height))
    }
}

/// The user's choice, remembered as the objects seen on one frame and which of them to keep.
struct InstanceSelection: Hashable, Sendable {
    var grid: LabelGrid
    var kept: Set<UInt8>
}

enum InstanceTracker {
    /// Smallest overlap that counts as "the same object".
    static let minimumIoU = 0.1

    /// For each label of `current`, the label of `previous` it overlaps most (by IoU), if enough.
    static func matches(_ current: LabelGrid, _ previous: LabelGrid) -> [UInt8: UInt8] {
        guard current.width == previous.width, current.height == previous.height else { return [:] }
        var intersections: [Int: Int] = [:]
        for (a, b) in zip(current.labels, previous.labels) where a != 0 && b != 0 {
            intersections[Int(a) << 8 | Int(b), default: 0] += 1
        }
        let currentAreas = current.areas, previousAreas = previous.areas
        var best: [UInt8: (label: UInt8, iou: Double)] = [:]
        for (key, overlap) in intersections.sorted(by: { $0.key < $1.key }) {
            let a = UInt8(key >> 8), b = UInt8(key & 0xff)
            let iou = Double(overlap) / Double(currentAreas[a]! + previousAreas[b]! - overlap)
            if iou >= minimumIoU, iou > (best[a]?.iou ?? 0) { best[a] = (b, iou) }
        }
        return best.mapValues(\.label)
    }

    /// Which labels to keep on the frame the user picks objects on.
    static func referenceKeep(_ grid: LabelGrid, selection: InstanceSelection?) -> Set<UInt8> {
        if let selection {
            let kept = Set(matches(grid, selection.grid).filter { selection.kept.contains($0.value) }.keys)
            if !kept.isEmpty { return kept }
        }
        return grid.largest.map { [$0] } ?? []
    }

    /// Carries the reference decision to every other frame, each one matched against its neighbour.
    /// Frames without detections give an empty set and do not break the chain.
    static func track(_ grids: [LabelGrid?], reference: Int, selection: InstanceSelection?) -> [Set<UInt8>] {
        var result = grids.map { _ in Set<UInt8>() }
        guard !grids.isEmpty else { return result }
        let detected = grids.indices.filter { grids[$0]?.largest != nil }
        guard let start = detected.min(by: { abs($0 - reference) < abs($1 - reference) }),
              let startGrid = grids[start] else { return result }
        result[start] = referenceKeep(startGrid, selection: selection)

        func propagate(_ order: [Int]) {
            var previousGrid = startGrid
            var previousKept = result[start]
            for i in order {
                guard let grid = grids[i], grid.largest != nil else { continue }
                var kept = Set(matches(grid, previousGrid).filter { previousKept.contains($0.value) }.keys)
                if kept.isEmpty { kept = [nearest(grid, to: previousGrid, labels: previousKept)] }
                result[i] = kept
                previousGrid = grid
                previousKept = kept
            }
        }
        propagate(Array(start + 1..<grids.count))
        propagate((0..<start).reversed())
        return result
    }

    /// Tracking was lost (a jump): take the object closest to where the kept ones were.
    private static func nearest(_ grid: LabelGrid, to previous: LabelGrid, labels: Set<UInt8>) -> UInt8 {
        let targets = labels.map { previous.center(of: $0) }
        return grid.instances.min { a, b in
            func distance(_ label: UInt8) -> CGFloat {
                let c = grid.center(of: label)
                return targets.map { hypot($0.x - c.x, $0.y - c.y) }.min() ?? 0
            }
            return distance(a) < distance(b)
        } ?? 0
    }
}

enum TextBoxes {
    /// Boxes are in 0...1 coordinates with the origin at the top left. `keyframes` maps a frame index to
    /// its detections; frames between two keyframes blend the matching boxes and keep the rest.
    static func interpolate(_ keyframes: [Int: [CGRect]], count: Int) -> [[CGRect]] {
        let keys = keyframes.keys.filter { $0 < count }.sorted()
        return (0..<count).map { i in
            let before = keys.last { $0 <= i }, after = keys.first { $0 >= i }
            guard let a = before, let b = after, a != b else { return keyframes[before ?? after ?? -1] ?? [] }
            let t = CGFloat(i - a) / CGFloat(b - a)
            var remaining = keyframes[b] ?? []
            var result: [CGRect] = []
            for box in keyframes[a] ?? [] {
                if let j = remaining.indices.filter({ remaining[$0].intersects(box) })
                    .max(by: { area(remaining[$0].intersection(box)) < area(remaining[$1].intersection(box)) }) {
                    let next = remaining.remove(at: j)
                    result.append(CGRect(x: box.minX + (next.minX - box.minX) * t, y: box.minY + (next.minY - box.minY) * t,
                                         width: box.width + (next.width - box.width) * t,
                                         height: box.height + (next.height - box.height) * t))
                } else {
                    result.append(box)
                }
            }
            return result + remaining
        }
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }
}
