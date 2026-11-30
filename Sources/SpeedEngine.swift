import AVFoundation
import Foundation

enum AudioMode: String, CaseIterable, Identifiable {
    case keepFast = "保留原聲 (花栗鼠加速)"
    case pitchCorrected = "音調修正 (正常人聲)"
    case mute = "完全靜音 (世界清靜)"
    case customBGM = "匯入背景音樂"
    var id: String { rawValue }
}

enum SpeedEngine {
    static let maxPitchCorrectedSpeed: Double = 32

    static func export(
        source: URL,
        bgm: URL?,
        speed: Double,
        fps: Int,
        audioMode: AudioMode,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaBoxError.noVideoTrack
        }
        let transform = try await srcVideo.load(.preferredTransform)
        let naturalSize = try await srcVideo.load(.naturalSize)
        let fullRange = CMTimeRange(start: .zero, duration: duration)

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw MediaBoxError.compositionFailed }
        try vTrack.insertTimeRange(fullRange, of: srcVideo, at: .zero)

        // Audio scaled beyond 32x is unreliable in AVFoundation, so drop it above that for both modes.
        let keepsOriginalAudio = (audioMode == .keepFast || audioMode == .pitchCorrected)
            && speed <= maxPitchCorrectedSpeed
        if keepsOriginalAudio,
           let srcAudio = try await asset.loadTracks(withMediaType: .audio).first,
           let aTrack = comp.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try aTrack.insertTimeRange(fullRange, of: srcAudio, at: .zero)
        }

        let newDuration = CMTimeMultiplyByFloat64(duration, multiplier: 1.0 / speed)
        comp.scaleTimeRange(fullRange, toDuration: newDuration)

        if audioMode == .customBGM, let bgm {
            let bgmAsset = AVURLAsset(url: bgm)
            let bgmDuration = try await bgmAsset.load(.duration)
            if bgmDuration.seconds > 0,
               let bgmSrc = try await bgmAsset.loadTracks(withMediaType: .audio).first,
               let bTrack = comp.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                var cursor = CMTime.zero
                while cursor < newDuration {
                    let len = CMTimeMinimum(bgmDuration, CMTimeSubtract(newDuration, cursor))
                    try bTrack.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: bgmSrc, at: cursor)
                    cursor = CMTimeAdd(cursor, len)
                }
            }
        }

        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = CGSize(width: max(2, abs(rect.width)), height: max(2, abs(rect.height)))
        videoComp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        layer.setTransform(transform, at: .zero)
        instruction.layerInstructions = [layer]
        videoComp.instructions = [instruction]

        guard let session = AVAssetExportSession(
            asset: comp, presetName: AVAssetExportPresetHighestQuality
        ) else { throw MediaBoxError.compositionFailed }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelSpeed-\(UUID().uuidString).mov")
        session.videoComposition = videoComp
        session.shouldOptimizeForNetworkUse = true
        session.audioTimePitchAlgorithm = (audioMode == .pitchCorrected) ? .spectral : .varispeed

        try await ExportRunner.run(session, to: outURL, as: .mov, onProgress: onProgress)
        return outURL
    }
}
