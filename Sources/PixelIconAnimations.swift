import SwiftUI

// MARK: - Function-specific pixel icon micro-animations

/// Tool icon with a semantic animation per function (no generic bouncing).
/// Icons are split into pixel layers that move independently at a low, sprite-like frame rate.
struct AnimatedPixelIcon: View {
    let icon: PixelIconType
    var pixelSize: CGFloat = 4

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled = true

    private var palette: [Character: Color] { icon.palette(for: colorScheme) }
    private var grid: [String] { icon.grid }
    private var side: CGFloat { CGFloat(grid.first?.count ?? 12) * pixelSize }

    var body: some View {
        if animationsEnabled && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                content(t)
                    .frame(width: side, height: CGFloat(grid.count) * pixelSize)
            }
        } else {
            sprite(grid)
                .frame(width: side, height: CGFloat(grid.count) * pixelSize)
        }
    }

    private func sprite(_ g: [String], _ p: [Character: Color]? = nil) -> PixelSpriteView {
        PixelSpriteView(grid: g, palette: p ?? palette, pixelSize: pixelSize)
    }

    /// Alternates flame colors so the exhaust looks hot and flickering.
    private func flamePalette(hot: Bool) -> [Character: Color] {
        guard hot else { return palette }
        var p = palette
        p["O"] = palette["Y"]
        p["Y"] = .white
        return p
    }

    /// Stepped value so motion snaps like a sprite.
    private func step(_ v: Double, _ unit: Double = 0.5) -> CGFloat {
        CGFloat((v / unit).rounded() * unit)
    }

    @ViewBuilder
    private func content(_ t: Double) -> some View {
        switch icon {
        case .timelapseRocket:
            // Grounded rocket shivering on the pad; exhaust flame grows and flickers.
            let rocketBody = PixelGrid.layer(grid) { _, y in y <= 8 }
            let flame = PixelGrid.layer(grid) { _, y in y >= 9 }
            let flicker = 1.0 + 0.35 * sin(t * 23) + 0.25 * sin(t * 37)
            ZStack {
                sprite(flame, flamePalette(hot: Int(t * 12) % 2 == 0))
                    .scaleEffect(x: 1 + 0.1 * (flicker - 1), y: max(0.6, flicker), anchor: UnitPoint(x: 0.5, y: 9.0 / 12.0))
                sprite(rocketBody)
                    .rotationEffect(.degrees(1.6 * sin(t * 31)), anchor: .bottom)
                    .offset(x: step(0.6 * sin(t * 47), 0.5) * pixelSize * 0.5)
            }

        case .scissors:
            // Two blades pivot around the center screw in a snipping rhythm.
            let bladeA = PixelGrid.layer(grid) { x, y in (y <= 3 && x < 6) || (y >= 7 && x >= 6) || (4...6).contains(y) }
            let bladeB = PixelGrid.layer(grid) { x, y in (y <= 3 && x >= 6) || (y >= 7 && x < 6) || (4...6).contains(y) }
            let cycle = (t * 1.6).truncatingRemainder(dividingBy: 1)
            // Quick close, slower open.
            let open = cycle < 0.3 ? 1 - cycle / 0.3 : (cycle - 0.3) / 0.7
            let angle = -4 + 14 * open
            let pivot = UnitPoint(x: 0.5, y: 5.5 / 12.0)
            ZStack {
                sprite(bladeA).rotationEffect(.degrees(angle), anchor: pivot)
                sprite(bladeB).rotationEffect(.degrees(-angle), anchor: pivot)
            }

        case .cropFrame:
            // Two L brackets slide in and out diagonally, framing the shot.
            let l1 = PixelGrid.layer(grid) { x, y in y == 2 || ((2...3).contains(x) && y != 7) }
            let l2 = PixelGrid.layer(grid) { x, y in y == 7 || ((8...9).contains(x) && y != 2) }
            // Brackets only move outward from the rest pose so they never cross into a "#" shape.
            let d = step(1.0 * (0.5 + 0.5 * sin(t * 3.2)), 0.5) * pixelSize
            ZStack {
                sprite(l1).offset(x: -d, y: -d)
                sprite(l2).offset(x: d, y: d)
            }

        case .compressor:
            // Arrows press in while the box squeezes.
            let arrowsTop = PixelGrid.layer(grid) { _, y in y <= 2 }
            let arrowsBottom = PixelGrid.layer(grid) { _, y in y >= 9 }
            let box = PixelGrid.layer(grid) { _, y in (3...8).contains(y) }
            let press = 0.5 + 0.5 * sin(t * 4)
            let d = step(press * 1.5, 0.5) * pixelSize
            ZStack {
                sprite(box).scaleEffect(x: 1 + 0.04 * press, y: 1 - 0.14 * press)
                sprite(arrowsTop).offset(y: d)
                sprite(arrowsBottom).offset(y: -d)
            }

        case .musicNote:
            // Sways to a beat.
            sprite(grid)
                .rotationEffect(.degrees(step(9 * sin(t * 5), 3)), anchor: .bottom)

        case .batchPhotos:
            // Back photo shuffles behind the front one.
            let back = PixelGrid.layer(grid) { x, y in y <= 1 || (x >= 9 && y <= 7) }
            let front = PixelGrid.layer(grid) { x, y in !(y <= 1 || (x >= 9 && y <= 7)) }
            let d = step(1.0 * sin(t * 3), 0.5) * pixelSize
            ZStack {
                sprite(back).offset(x: d, y: -d)
                sprite(front)
            }

        case .ghostPrivacy:
            // Fades in and out: data vanishing.
            sprite(grid)
                .opacity(0.45 + 0.55 * (0.5 + 0.5 * sin(t * 2.4)))
                .offset(x: step(sin(t * 1.7), 0.5) * pixelSize)

        case .stitchPuzzle:
            // Top and bottom rows of pieces snap together and apart.
            let top = PixelGrid.layer(grid) { _, y in y <= 3 }
            let bottom = PixelGrid.layer(grid) { _, y in y >= 5 }
            let gap = step(1.5 * max(0, sin(t * 3)), 0.5) * pixelSize
            ZStack {
                sprite(top).offset(y: -gap)
                sprite(bottom).offset(y: gap)
            }

        case .pdfScroll:
            // Page turn.
            sprite(grid)
                .rotation3DEffect(.degrees(25 * sin(t * 2.2)), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.6)

        case .sticker:
            // Bottom-right corner peels up and flips back.
            let body = PixelGrid.layer(grid) { x, y in !(x >= 8 && y >= 8) }
            let corner = PixelGrid.layer(grid) { x, y in x >= 8 && y >= 8 }
            let peel = 0.5 + 0.5 * sin(t * 3.0)
            let d = step(peel * 1.2, 0.5) * pixelSize
            ZStack {
                sprite(body)
                sprite(corner)
                    .scaleEffect(x: 1.0 - 0.15 * peel, y: 1.0 - 0.15 * peel, anchor: .topLeading)
                    .rotationEffect(.degrees(-14 * peel), anchor: .topLeading)
                    .offset(x: -d * 0.6, y: -d * 0.6)
            }

        case .mascotBot:
            // Gentle pulse.
            sprite(grid).scaleEffect(1 + 0.05 * sin(t * 3))
        }
    }
}

// MARK: - Social tiles: squash-and-stretch

/// Compresses on Y while widening on X, anchored to the bottom.
struct SquashStretch: ViewModifier {
    var speed: Double = 3.2
    var phase: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled = true

    func body(content: Content) -> some View {
        if animationsEnabled && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate * speed + phase
                let s = sin(t)
                let squash = s > 0 ? s * s : 0   // brief press, then rest
                content.scaleEffect(x: 1 + 0.12 * squash, y: 1 - 0.16 * squash, anchor: .bottom)
            }
        } else {
            content
        }
    }
}

extension View {
    func squashStretch(phase: Double = 0) -> some View {
        modifier(SquashStretch(phase: phase))
    }
}

// MARK: - Grid helpers

enum PixelGrid {
    /// Returns a copy of `grid` keeping only the pixels where `keep(x, y)` is true.
    static func layer(_ grid: [String], keep: (Int, Int) -> Bool) -> [String] {
        grid.enumerated().map { y, row in
            String(row.enumerated().map { x, ch in keep(x, y) ? ch : "." })
        }
    }
}
