import CoreGraphics
import Foundation

// MARK: - Sticker settings shared by the editor, the preview and the export

enum StickerStyle: String, CaseIterable, Identifiable, Sendable {
    case original = "原圖"
    case comic = "漫畫"
    case cartoon = "卡通"
    case pixel = "像素"
    case sketch = "素描"

    var id: String { rawValue }
}

enum StickerCaptionPosition: String, CaseIterable, Identifiable, Sendable {
    case top = "上"
    case bottom = "下"

    var id: String { rawValue }
}

struct StickerRGB: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = StickerRGB(hex: 0xFFFFFF)
    static let black = StickerRGB(hex: 0x111111)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    var hex: UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue > 0.6 }
}

enum StickerOutlineKind: String, CaseIterable, Identifiable, Sendable {
    case none = "無"
    case white = "白"
    case black = "黑"
    case color = "彩色"

    var id: String { rawValue }
}

enum StickerOutlineThickness: String, CaseIterable, Identifiable, Sendable {
    case thin = "細"
    case medium = "中"
    case thick = "粗"

    var id: String { rawValue }

    /// Outline radius in pixels of the 512 canvas.
    var radius: CGFloat {
        switch self {
        case .thin: return 4
        case .medium: return 8
        case .thick: return 14
        }
    }
}

struct StickerOutline: Hashable, Sendable {
    var color: StickerRGB
    var radius: CGFloat
}

enum StickerCaptionPreset: String, CaseIterable, Identifiable, Sendable {
    case cute = "可愛圓體"
    case comic = "漫畫字"
    case pop = "普普"
    case threeD = "3D"
    case minimal = "簡約"
    // Apple fonts that iOS downloads on demand.
    case kaiti = "楷體"
    case yuanti = "圓體"
    case wawati = "娃娃體"
    case hanzipen = "翩翩體"
    case hannotate = "手札體"
    case xingkai = "行楷"

    var id: String { rawValue }

    /// PostScript name of the font to download, or nil for bundled and system fonts.
    var downloadName: String? {
        switch self {
        case .cute, .comic, .pop, .threeD, .minimal: return nil
        case .kaiti: return "STKaitiTC-Regular"
        case .yuanti: return "STYuanti-TC-Regular"
        case .wawati: return "DFWaWaTC-W5"
        case .hanzipen: return "HanziPenTC-W3"
        case .hannotate: return "HannotateTC-W5"
        case .xingkai: return "STXingkaiTC-Light"
        }
    }
}

enum StickerCaptionAnimation: String, CaseIterable, Identifiable, Sendable {
    case none = "無"
    case bounce = "彈跳"
    case wiggle = "搖擺"
    case typewriter = "逐字出現"
    case pulse = "放大縮小"

    var id: String { rawValue }
}

/// Where the caption is on one frame of the loop. Distances are in 512 canvas units.
struct CaptionMotion: Equatable, Sendable {
    var offsetY: CGFloat = 0
    var angle: CGFloat = 0
    var scale: CGFloat = 1
    /// How many characters are visible; nil shows all of them.
    var visibleCharacters: Int?

    static let bounceHeight: CGFloat = 14
    static let wiggleAngle: CGFloat = .pi / 30
    static let pulseAmount: CGFloat = 0.12

    /// Motion for frame `index` of `count`. Whole cycles (about one a second) keep the loop seamless.
    static func at(_ animation: StickerCaptionAnimation, index: Int, count: Int, fps: Int, characters: Int) -> CaptionMotion {
        var motion = CaptionMotion()
        guard count > 0 else { return motion }
        let phase = CGFloat(index) / CGFloat(count)
        let cycles = max(1, (Double(count) / Double(max(1, fps))).rounded())
        let wave = sin(2 * .pi * CGFloat(cycles) * phase)
        switch animation {
        case .none:
            break
        case .bounce:
            motion.offsetY = -abs(sin(.pi * CGFloat(cycles) * phase)) * bounceHeight
        case .wiggle:
            motion.angle = wave * wiggleAngle
        case .pulse:
            motion.scale = 1 + wave * pulseAmount
        case .typewriter:
            // Type during the first 70% of the loop, then hold the whole text.
            motion.visibleCharacters = min(characters, 1 + Int(phase / 0.7 * CGFloat(characters)))
        }
        return motion
    }
}

enum StickerPalette {
    static let captionColors: [StickerRGB] = [
        .white, .black, StickerRGB(hex: 0xFF4D6D), StickerRGB(hex: 0xFFD60A),
        StickerRGB(hex: 0x2F80ED), StickerRGB(hex: 0x34C759)
    ]
}

struct StickerCaption: Hashable, Sendable {
    var text: String = ""
    var preset: StickerCaptionPreset = .comic
    var color: StickerRGB = .white
    var position: StickerCaptionPosition = .bottom
    var animation: StickerCaptionAnimation = .none
    /// The downloaded font once it is usable; nil draws with the system font.
    var downloadedFont: String?

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct StickerRequest: Equatable, Sendable {
    var videoURL: URL
    var startTime: Double
    var duration: Double
    var fps: Int
    var style: StickerStyle = .original
    var removeBackground: Bool = true
    var outline: StickerOutline?
    var caption = StickerCaption()
    var removeText: Bool = false
    /// Which detected objects to keep; nil keeps the largest one.
    var selection: InstanceSelection?
}
