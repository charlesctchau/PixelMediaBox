import Foundation

// MARK: - Per-tool @AppStorage keys, validation, and global reset

enum ToolSettings {
    // Speed tool
    static let speedMultiplier = "pmb.speed.multiplier"
    static let speedAudioMode = "pmb.speed.audioMode"
    static let speedFPS = "pmb.speed.fps"
    static let speedLockedTarget = "pmb.speed.lockedTarget"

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

    static let allKeys: [String] = [
        speedMultiplier, speedAudioMode, speedFPS, speedLockedTarget,
        compressPreset, compressCodec,
        cropAspect,
        audioGifMode, audioGifWidth, audioGifFPS,
        batchFormat, batchScale, batchQuality,
        stitchDirection, stitchSpacing, stitchWatermarkText, stitchWatermarkOpacity,
        pdfLayout, pdfScanEnhance
    ]

    /// Removes all saved tool preferences so every tool falls back to its default values.
    static func resetAll() {
        let defaults = UserDefaults.standard
        for key in allKeys {
            defaults.removeObject(forKey: key)
        }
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
