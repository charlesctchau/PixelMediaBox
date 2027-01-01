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
    case handwriting = "手寫"
    case minimal = "簡約"

    var id: String { rawValue }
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
