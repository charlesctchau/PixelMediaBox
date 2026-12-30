import SwiftUI

// Adaptive subtle fills for chips, rows, and active pills on glass surfaces
extension Color {
    static func glassChipFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.22)
    }

    static func glassRowFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.14)
    }

    static func glassSelectedPill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.50)
    }

    static func glassTrackFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.35)
    }
}

// iOS Glassmorphism Card Modifier
struct iOSGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tintColor: Color = .white
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let tintOpacity: Double = isDark ? (tintColor == .white ? 0.05 : 0.12) : 0.08
        content
            .background(.ultraThinMaterial)
            .background(tintColor.opacity(tintOpacity))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.24 : 0.65),
                                Color.white.opacity(isDark ? 0.07 : 0.15),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
            .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.15), radius: 12, x: 0, y: 6)
    }
}

extension View {
    func iosGlass(cornerRadius: CGFloat = 24, tint: Color = .white) -> some View {
        modifier(iOSGlassCard(cornerRadius: cornerRadius, tintColor: tint))
    }
}

// Pure SwiftUI 8-Bit Pixel Art Renderer
struct PixelSpriteView: View {
    let grid: [String]
    let palette: [Character: Color]
    var pixelSize: CGFloat = 4
    var animated: Bool = false

    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animated && animationsEnabled && !reduceMotion {
            // Sprite-style idle: hop one pixel and squash, stepped at a low frame rate.
            TimelineView(.periodic(from: .now, by: 0.18)) { context in
                let phase = abs(grid.joined().hashValue) % 8
                let tick = (Int(context.date.timeIntervalSinceReferenceDate / 0.18) + phase) % 8
                let hop: [CGFloat] = [0, 0, -1, -2, -2, -1, 0, 0]
                let squash: CGFloat = tick == 0 ? 0.92 : 1
                sprite
                    .scaleEffect(x: 2 - squash, y: squash, anchor: .bottom)
                    .offset(y: hop[tick] * pixelSize)
            }
        } else {
            sprite
        }
    }

    private var sprite: some View {
        Canvas { context, _ in
            for (rowIndex, row) in grid.enumerated() {
                for (colIndex, char) in row.enumerated() {
                    if let color = palette[char] {
                        let rect = CGRect(
                            x: CGFloat(colIndex) * pixelSize,
                            y: CGFloat(rowIndex) * pixelSize,
                            width: pixelSize,
                            height: pixelSize
                        )
                        context.fill(Path(rect), with: .color(color))
                    }
                }
            }
        }
        .frame(
            width: CGFloat(grid.first?.count ?? 0) * pixelSize,
            height: CGFloat(grid.count) * pixelSize
        )
    }
}

// Built-in Funny Pixel Icons (12x12 Grids)
enum PixelIconType {
    case mascotBot
    case timelapseRocket
    case scissors
    case compressor
    case cropFrame
    case musicNote
    case batchPhotos
    case ghostPrivacy
    case stitchPuzzle
    case pdfScroll
    case sticker

    var grid: [String] {
        switch self {
        case .mascotBot:
            return [
                "...BBBBBB...",
                "..BWWWWWWB..",
                ".BWKWWWWKWB.",
                ".BWKWWWWKWB.",
                ".BWWWWWWWWB.",
                ".BWWRRRRWWB.",
                "..BWWWWWWB..",
                "...BBBBBB...",
                "..BBYYYYBB..",
                ".BYYBBBBYYB.",
                ".B..BBBB..B.",
                "....B..B...."
            ]
        case .timelapseRocket:
            return [
                ".....RR.....",
                "....RRRR....",
                "...RWWWWR...",
                "...RWBBWR...",
                "..RWWBBWWR..",
                "..RWWWWWWWR.",
                ".RRWWWWWWRR.",
                "RRRWWWWWWRRR",
                "R..RRRRRR..R",
                "....OYYO....",
                "....OYYO....",
                ".....OO....."
            ]
        case .scissors:
            return [
                ".BB......BB.",
                "B..B....B..B",
                "B..B....B..B",
                ".BB..BB..BB.",
                "....BBBB....",
                ".....BB.....",
                "....BBBB....",
                "...BB..BB...",
                "..BB....BB..",
                ".BB......BB.",
                "BB........BB",
                "B..........B"
            ]
        case .compressor:
            return [
                "....YYYY....",
                "...YYYYYY...",
                "....YYYY....",
                "BBBBBBBBBBBB",
                "B.GGGGGGGG.B",
                "B.GWWWWWWG.B",
                "B.GWWWWWWG.B",
                "B.GGGGGGGG.B",
                "BBBBBBBBBBBB",
                "....YYYY....",
                "...YYYYYY...",
                "....YYYY...."
            ]
        case .cropFrame:
            return [
                "..BB........",
                "..BB........",
                "BBBBBBBBBB..",
                "..BB....BB..",
                "..BB....BB..",
                "..BB....BB..",
                "..BB....BB..",
                "..BBBBBBBBBB",
                "........BB..",
                "........BB..",
                "............",
                "............"
            ]
        case .musicNote:
            return [
                ".....BBBBBB.",
                ".....BPPPPB.",
                ".....BPPPPB.",
                ".....B....B.",
                ".....B....B.",
                ".....B....B.",
                "..BBBB..BBBB",
                ".BPPPPBBPPPP",
                ".BPPPPBBPPPP",
                "..BBBB..BBBB",
                "............",
                "............"
            ]
        case .batchPhotos:
            return [
                "...BBBBBBBB.",
                "...BWWWWWWB.",
                ".BBBBBBBB.B.",
                ".BWWWWWWB.B.",
                ".BWYYYYWB.B.",
                ".BWWWWWWB.B.",
                ".BWGGGWWB.B.",
                ".BWGGGGGBBB.",
                ".BBBBBBBB...",
                "............",
                "............",
                "............"
            ]
        case .ghostPrivacy:
            return [
                "....BBBB....",
                "..BBWWWWBB..",
                ".BWWWWWWWWB.",
                ".BWKKWWKKWB.",
                ".BWKKWWKKWB.",
                ".BWWWWWWWWB.",
                ".BWWWRRWWWB.",
                ".BWWWWWWWWB.",
                ".BWWWWWWWWB.",
                ".BW.BWWB.WB.",
                ".B..B..B..B.",
                "............"
            ]
        case .stitchPuzzle:
            return [
                "..BBBB.BBBB.",
                ".BCCCCBYYYYB",
                ".BCCCCBYYYYB",
                "..BBBB.BBBB.",
                "............",
                "..BBBB.BBBB.",
                ".BPPPPBGGGGB",
                ".BPPPPBGGGGB",
                "..BBBB.BBBB.",
                "............",
                "............",
                "............"
            ]
        case .pdfScroll:
            return [
                "..BBBBBBB...",
                ".BWWWWWWWB..",
                ".BWRRRWWWB..",
                ".BWRRRWWWB..",
                ".BWWWWWWWB..",
                ".BWBBBBWWB..",
                ".BWWWWWWWB..",
                ".BWBBBBWWB..",
                ".BWWWWWWWB..",
                "..BBBBBBB...",
                "............",
                "............"
            ]
        case .sticker:
            return [
                "...BBBBBB...",
                "..BYYYYYYB..",
                ".BYYYYYYYYB.",
                "BYYKYYYYKYYB",
                "BYYKYYYYKYYB",
                "BYYYYYYYYYYB",
                "BYYRYYYYRYYB",
                "BYYYRRRRYYYB",
                ".BYYYYYYWWB.",
                "..BYYYYWWB..",
                "...BBBBWB...",
                "............"
            ]
        }
    }

    static let defaultPalette: [Character: Color] = [
        "B": Color(red: 0.12, green: 0.14, blue: 0.22),
        "W": .white,
        "K": .black,
        "R": Color(red: 1.0, green: 0.32, blue: 0.38),
        "Y": Color(red: 1.0, green: 0.82, blue: 0.20),
        "O": Color(red: 1.0, green: 0.52, blue: 0.15),
        "G": Color(red: 0.22, green: 0.85, blue: 0.52),
        "C": Color(red: 0.20, green: 0.78, blue: 0.98),
        "P": Color(red: 0.72, green: 0.42, blue: 0.98)
    ]

    /// Adapts dark outline/silhouette ink for readability on dark glass surfaces.
    func palette(for colorScheme: ColorScheme) -> [Character: Color] {
        guard colorScheme == .dark else { return Self.defaultPalette }
        var p = Self.defaultPalette
        switch self {
        case .scissors, .cropFrame:
            p["B"] = Color(red: 0.90, green: 0.94, blue: 1.0)
        default:
            p["B"] = Color(red: 0.36, green: 0.42, blue: 0.56)
        }
        return p
    }
}
