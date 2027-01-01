import XCTest
@testable import StickerCore

final class StickerTrackingTests: XCTestCase {
    /// A 40x40 map with square objects given as (label, x, y, size).
    private func grid(_ objects: [(UInt8, Int, Int, Int)]) -> LabelGrid {
        var labels = [UInt8](repeating: 0, count: 1600)
        for (label, x, y, size) in objects {
            for row in y..<y + size {
                for column in x..<x + size { labels[row * 40 + column] = label }
            }
        }
        return LabelGrid(width: 40, height: 40, labels: labels)
    }

    func testDefaultKeepsLargest() {
        let frames = [grid([(1, 0, 0, 8), (2, 20, 20, 14)])]
        XCTAssertEqual(InstanceTracker.track(frames, reference: 0, selection: nil), [[2]])
    }

    func testFollowsObjectWhenLabelsSwapAndSizesChange() {
        // The big object is label 1, then label 2; later the other one grows bigger than it.
        let frames = [
            grid([(1, 2, 2, 12), (2, 24, 24, 8)]),
            grid([(2, 4, 2, 12), (1, 24, 24, 8)]),
            grid([(2, 6, 2, 10), (1, 22, 22, 16)]),
        ]
        XCTAssertEqual(InstanceTracker.track(frames, reference: 0, selection: nil), [[1], [2], [2]])
    }

    func testSelectionAppliesToEveryFrameFromTheReference() {
        let frames = [
            grid([(1, 2, 2, 12), (2, 24, 24, 8)]),
            grid([(1, 3, 2, 12), (2, 25, 24, 8)]),
            grid([(1, 4, 2, 12), (2, 26, 24, 8)]),
        ]
        let small = InstanceSelection(grid: frames[1], kept: [2])
        XCTAssertEqual(InstanceTracker.track(frames, reference: 1, selection: small), [[2], [2], [2]])
        let both = InstanceSelection(grid: frames[1], kept: [1, 2])
        XCTAssertEqual(InstanceTracker.track(frames, reference: 1, selection: both), [[1, 2], [1, 2], [1, 2]])
    }

    func testMissingFramesDoNotBreakTheChain() {
        let frames: [LabelGrid?] = [grid([(1, 2, 2, 12), (2, 24, 24, 8)]), nil, grid([]), grid([(2, 4, 2, 12), (1, 24, 24, 8)])]
        let selection = InstanceSelection(grid: grid([(1, 2, 2, 12), (2, 24, 24, 8)]), kept: [2])
        XCTAssertEqual(InstanceTracker.track(frames, reference: 0, selection: selection), [[2], [], [], [1]])
    }

    func testStaleSelectionFallsBackToLargest() {
        let old = InstanceSelection(grid: grid([(1, 30, 30, 5)]), kept: [1])
        XCTAssertEqual(InstanceTracker.referenceKeep(grid([(1, 0, 0, 8), (2, 10, 10, 14)]), selection: old), [2])
    }

    func testHitTestAllowsNearMisses() {
        let map = grid([(3, 10, 10, 10)])
        XCTAssertEqual(map.label(atX: 0.4, y: 0.4), 3)
        XCTAssertEqual(map.label(atX: 0.2, y: 0.4), 3)
        XCTAssertNil(map.label(atX: 0.95, y: 0.95))
    }

    func testTextBoxesBlendBetweenKeyframes() {
        let a = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1), b = CGRect(x: 0.25, y: 0.1, width: 0.2, height: 0.1)
        let result = TextBoxes.interpolate([0: [a], 3: [b]], count: 5)
        XCTAssertEqual(result[0], [a])
        XCTAssertEqual(result[1][0].minX, 0.15, accuracy: 1e-9)
        XCTAssertEqual(result[2][0].minX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(result[3], [b])
        XCTAssertEqual(result[4], [b])
        // A box seen on one side only stays for the whole gap.
        XCTAssertEqual(TextBoxes.interpolate([0: [a], 3: []], count: 4)[1], [a])
        XCTAssertEqual(TextBoxes.interpolate([:], count: 2), [[], []])
    }
}

final class CaptionMotionTests: XCTestCase {
    private func motions(_ animation: StickerCaptionAnimation, count: Int = 16, characters: Int = 5) -> [CaptionMotion] {
        (0..<count).map { CaptionMotion.at(animation, index: $0, count: count, fps: 8, characters: characters) }
    }

    func testStillCaptionDoesNotMove() {
        XCTAssertEqual(motions(.none), Array(repeating: CaptionMotion(), count: 16))
    }

    func testEveryAnimationStartsAtRestAndMoves() {
        for animation in StickerCaptionAnimation.allCases where animation != .none {
            let all = motions(animation)
            XCTAssertGreaterThan(Set(all.map { "\($0)" }).count, 2, animation.rawValue)
            if animation != .typewriter { XCTAssertEqual(all[0], CaptionMotion(), animation.rawValue) }
        }
    }

    func testBounceOnlyGoesUpWithinItsHeight() {
        XCTAssertTrue(motions(.bounce).allSatisfy { $0.offsetY <= 0 && $0.offsetY >= -CaptionMotion.bounceHeight })
    }

    func testTypewriterRevealsInOrderAndThenHolds() {
        let shown = motions(.typewriter).compactMap(\.visibleCharacters)
        XCTAssertEqual(shown.first, 1)
        XCTAssertEqual(shown, shown.sorted())
        XCTAssertEqual(Array(shown.suffix(4)), [5, 5, 5, 5])
    }
}
