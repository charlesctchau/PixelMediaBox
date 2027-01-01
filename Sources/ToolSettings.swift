import Foundation
import SwiftUI
import UIKit

// MARK: - App-wide appearance & feedback preferences

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "跟隨系統"
    case light = "淺色"
    case dark = "深色"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }
}

enum AppSettings {
    static let appearance = "pmb.app.appearance"
    static let hapticsEnabled = "pmb.app.hapticsEnabled"
    static let animationsEnabled = "pmb.app.animationsEnabled"

    static var isHapticsEnabled: Bool {
        if UserDefaults.standard.object(forKey: hapticsEnabled) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: hapticsEnabled)
    }

    static var isAnimationsEnabled: Bool {
        if UserDefaults.standard.object(forKey: animationsEnabled) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: animationsEnabled)
    }

    static func resetAll() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: appearance)
        defaults.removeObject(forKey: hapticsEnabled)
        defaults.removeObject(forKey: animationsEnabled)
    }
}

@MainActor
enum HapticFeedback {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard AppSettings.isHapticsEnabled else { return }
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.impactOccurred()
    }

    static func selection() {
        guard AppSettings.isHapticsEnabled else { return }
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard AppSettings.isHapticsEnabled else { return }
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(type)
    }
}

// MARK: - Per-tool @AppStorage keys, validation, and global reset

enum ToolSettings {
    // Speed tool
    static let speedMultiplier = "pmb.speed.multiplier"
    static let speedAudioMode = "pmb.speed.audioMode"
    static let speedFPS = "pmb.speed.fps"
    static let speedLockedTarget = "pmb.speed.lockedTarget"
    static let speedReverse = "pmb.speed.reverse"

    // Compress tool
    static let compressPreset = "pmb.compress.preset"
    static let compressCodec = "pmb.compress.codec"

    // Crop / Rotate tool
    static let cropAspect = "pmb.crop.aspect"

    // Audio / GIF tool
    static let audioGifMode = "pmb.audiogif.mode"
    static let audioGifWidth = "pmb.audiogif.gifWidth"
    static let audioGifFPS = "pmb.audiogif.gifFPS"

    // Batch photo tool
    static let batchFormat = "pmb.batch.format"
    static let batchScale = "pmb.batch.scale"
    static let batchQuality = "pmb.batch.quality"

    // Stitch & Watermark tool
    static let stitchDirection = "pmb.stitch.direction"
    static let stitchSpacing = "pmb.stitch.spacing"
    static let stitchWatermarkText = "pmb.stitch.watermarkText"
    static let stitchWatermarkOpacity = "pmb.stitch.watermarkOpacity"

    // Images to PDF tool
    static let pdfLayout = "pmb.pdf.layout"
    static let pdfScanEnhance = "pmb.pdf.scanEnhance"

    // Sticker Maker tool
    static let stickerDuration = "pmb.sticker.duration"
    static let stickerFPS = "pmb.sticker.fps"
    static let stickerStyle = "pmb.sticker.style"
    static let stickerRemoveBG = "pmb.sticker.removeBG"
    static let stickerOutlineKind = "pmb.sticker.outlineKind"
    static let stickerOutlineColor = "pmb.sticker.outlineColor"
    static let stickerOutlineWidth = "pmb.sticker.outlineWidth"
    static let stickerCaptionStyle = "pmb.sticker.captionStyle"
    static let stickerCaptionColor = "pmb.sticker.captionColor"
    static let stickerCaptionAnimation = "pmb.sticker.captionAnimation"
    static let stickerRemoveText = "pmb.sticker.removeText"
    static let stickerCaptionPos = "pmb.sticker.captionPos"

    static let allKeys: [String] = [
        speedMultiplier, speedAudioMode, speedFPS, speedLockedTarget, speedReverse,
        compressPreset, compressCodec,
        cropAspect,
        audioGifMode, audioGifWidth, audioGifFPS,
        batchFormat, batchScale, batchQuality,
        stitchDirection, stitchSpacing, stitchWatermarkText, stitchWatermarkOpacity,
        pdfLayout, pdfScanEnhance,
        stickerDuration, stickerFPS, stickerStyle, stickerRemoveBG, stickerCaptionPos,
        stickerOutlineKind, stickerOutlineColor, stickerOutlineWidth, stickerCaptionStyle, stickerCaptionColor, stickerCaptionAnimation, stickerRemoveText
    ]

    /// Removes all saved tool and app preferences so everything falls back to defaults.
    static func resetAll() {
        let defaults = UserDefaults.standard
        for key in allKeys {
            defaults.removeObject(forKey: key)
        }
        AppSettings.resetAll()
    }

    // MARK: - Clamping helpers

    static func clamp(_ value: Double, to range: ClosedRange<Double>, step: Double? = nil) -> Double {
        guard value.isFinite else { return range.lowerBound }
        let clamped = min(range.upperBound, max(range.lowerBound, value))
        guard let step, step > 0 else { return clamped }
        let stepped = (clamped / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, stepped))
    }

    static func clampOption<T: Equatable>(_ value: T, allowed: [T], fallback: T) -> T {
        allowed.contains(value) ? value : fallback
    }

    static func clampEnum<T: RawRepresentable>(_ raw: String, fallback: T) -> T where T.RawValue == String {
        T(rawValue: raw) ?? fallback
    }
}
