import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

// MARK: - Tool 2: Lossless Trim & Merge Engine

struct VideoClipSegment: Identifiable {
    let id = UUID()
    let url: URL
    var name: String
    var duration: Double
    var trimStart: Double
    var trimEnd: Double
}

enum TrimMergeEngine {
    static func export(
        clips: [VideoClipSegment],
        fill: Bool = false,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard !clips.isEmpty else {
            throw MediaBoxError.invalidParameters(L("請至少選擇一支影片"))
        }

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MediaBoxError.compositionFailed
        }
        let aTrack = comp.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursor = CMTime.zero
        var firstTransform: CGAffineTransform?
        // Per-segment orientation info, used to normalize mixed portrait/landscape clips.
        var segments: [(start: CMTime, transform: CGAffineTransform, size: CGSize)] = []

        for clip in clips {
            let start = max(0, clip.trimStart)
            let end = max(start + 0.1, clip.trimEnd)
            let asset = AVURLAsset(url: clip.url)
            guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
                throw MediaBoxError.noVideoTrack
            }

            let clipTransform = try await srcVideo.load(.preferredTransform)
            let clipSize = try await srcVideo.load(.naturalSize)
            if firstTransform == nil {
                firstTransform = clipTransform
                vTrack.preferredTransform = clipTransform
            }
            segments.append((cursor, clipTransform, clipSize))

            let range = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: end - start, preferredTimescale: 600)
            )
            try vTrack.insertTimeRange(range, of: srcVideo, at: cursor)

            if let aTrack, let srcAudio = try await asset.loadTracks(withMediaType: .audio).first {
                try? aTrack.insertTimeRange(range, of: srcAudio, at: cursor)
            }

            cursor = CMTimeAdd(cursor, range.duration)
        }

        // Use Passthrough preset for single clip or compatible tracks; fallback to HighestQuality if needed
        let preset = clips.count == 1 ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: comp, presetName: preset)
                ?? AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaBoxError.compositionFailed
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelCutMerge-\(UUID().uuidString).mov")
        session.shouldOptimizeForNetworkUse = true
        if clips.count > 1 {
            session.videoComposition = Self.normalizedComposition(
                track: vTrack, segments: segments, duration: comp.duration, fill: fill
            )
        }

        try await ExportRunner.run(session, to: outURL, as: .mov, onProgress: onProgress)
        return outURL
    }
}

extension TrimMergeEngine {
    /// Fits every segment into the first clip's oriented frame (aspect-fit or aspect-fill, centered).
    fileprivate static func normalizedComposition(
        track: AVMutableCompositionTrack,
        segments: [(start: CMTime, transform: CGAffineTransform, size: CGSize)],
        duration: CMTime,
        fill: Bool
    ) -> AVMutableVideoComposition {
        func oriented(_ t: CGAffineTransform, _ size: CGSize) -> CGRect {
            CGRect(origin: .zero, size: size).applying(t)
        }
        let first = oriented(segments[0].transform, segments[0].size)
        let renderSize = CGSize(
            width: max(2, floor(abs(first.width) / 2) * 2),
            height: max(2, floor(abs(first.height) / 2) * 2)
        )

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        for seg in segments {
            let box = oriented(seg.transform, seg.size)
            let w = max(1, abs(box.width)), h = max(1, abs(box.height))
            // Aspect-fit keeps the whole frame (black bars); aspect-fill crops the overflow.
            let scale = fill
                ? max(renderSize.width / w, renderSize.height / h)
                : min(renderSize.width / w, renderSize.height / h)
            let t = seg.transform
                .concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(
                    translationX: (renderSize.width - w * scale) / 2,
                    y: (renderSize.height - h * scale) / 2
                ))
            layer.setTransform(t, at: seg.start)
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]

        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = renderSize
        videoComp.frameDuration = CMTime(value: 1, timescale: 30)
        videoComp.instructions = [instruction]
        return videoComp
    }
}

// MARK: - Tool 3: Video Compression Engine

enum VideoCodecOption: String, CaseIterable, Identifiable {
    case hevc = "HEVC (H.265 高壓縮)"
    case h264 = "H.264 (最佳相容性)"
    var id: String { rawValue }
}

enum VideoQualityPreset: String, CaseIterable, Identifiable {
    case light = "輕度壓縮 (1080p 高畫質)"
    case balanced = "均衡推薦 (720p 傳訊用)"
    case extreme = "極限瘦身 (540p 小體積)"
    var id: String { rawValue }

    var estimatedFactor: Double {
        switch self {
        case .light: return 0.55
        case .balanced: return 0.30
        case .extreme: return 0.15
        }
    }

    var targetShortSide: CGFloat {
        switch self {
        case .light: return 1080
        case .balanced: return 720
        case .extreme: return 540
        }
    }

    func avPreset(for codec: VideoCodecOption) -> String {
        switch (codec, self) {
        case (.hevc, .light): return AVAssetExportPresetHEVC1920x1080
        case (.hevc, .balanced): return AVAssetExportPreset1280x720
        case (.hevc, .extreme): return AVAssetExportPreset960x540
        case (.h264, .light): return AVAssetExportPreset1920x1080
        case (.h264, .balanced): return AVAssetExportPreset1280x720
        case (.h264, .extreme): return AVAssetExportPreset960x540
        }
    }
}

enum VideoCompressEngine {
    static func compress(
        source: URL,
        codec: VideoCodecOption,
        quality: VideoQualityPreset,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)

        // AVFoundation only ships an HEVC preset for 1080p, so for 720p/540p we
        // downscale ourselves and export with the HEVC "highest quality" preset.
        if codec == .hevc && quality != .light {
            return try await compressHEVCScaled(asset: asset, quality: quality, onProgress: onProgress)
        }

        let preferredPreset = quality.avPreset(for: codec)
        let compatible = await AVAssetExportSession.compatibilityCheck(
            asset: asset, presetName: preferredPreset, outputFileType: .mp4
        )
        let chosenPreset = compatible ? preferredPreset : AVAssetExportPresetMediumQuality

        guard let session = AVAssetExportSession(asset: asset, presetName: chosenPreset) else {
            throw MediaBoxError.compositionFailed
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelCompressed-\(UUID().uuidString).mp4")
        session.shouldOptimizeForNetworkUse = true

        try await ExportRunner.run(session, to: outURL, as: .mp4, onProgress: onProgress)
        return outURL
    }
}

extension VideoCompressEngine {
    fileprivate static func compressHEVCScaled(
        asset: AVURLAsset,
        quality: VideoQualityPreset,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let duration = try await asset.load(.duration)
        guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaBoxError.noVideoTrack
        }
        let naturalSize = try await srcVideo.load(.naturalSize)
        let preferred = try await srcVideo.load(.preferredTransform)
        let nominalFPS = try await srcVideo.load(.nominalFrameRate)
        let fullRange = CMTimeRange(start: .zero, duration: duration)

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw MediaBoxError.compositionFailed }
        try vTrack.insertTimeRange(fullRange, of: srcVideo, at: .zero)

        if let srcAudio = try await asset.loadTracks(withMediaType: .audio).first,
           let aTrack = comp.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? aTrack.insertTimeRange(fullRange, of: srcAudio, at: .zero)
        }

        let bounds = CGRect(origin: .zero, size: naturalSize).applying(preferred)
        let w = abs(bounds.width), h = abs(bounds.height)
        let scale = min(1.0, quality.targetShortSide / max(1, min(w, h)))  // never upscale
        let t = preferred
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let renderSize = CGSize(
            width: max(2, floor(w * scale / 2) * 2),
            height: max(2, floor(h * scale / 2) * 2)
        )

        let fps = nominalFPS > 0 ? min(60, max(1, Int(nominalFPS.rounded()))) : 30
        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = renderSize
        videoComp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        layer.setTransform(t, at: .zero)
        instruction.layerInstructions = [layer]
        videoComp.instructions = [instruction]

        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHEVCHighestQuality)
                ?? AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaBoxError.compositionFailed
        }
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelCompressed-\(UUID().uuidString).mov")
        session.videoComposition = videoComp
        session.shouldOptimizeForNetworkUse = true

        try await ExportRunner.run(session, to: outURL, as: .mov, onProgress: onProgress)
        return outURL
    }
}

extension AVAssetExportSession {
    static func compatibilityCheck(asset: AVAsset, presetName: String, outputFileType: AVFileType) async -> Bool {
        await withCheckedContinuation { cont in
            AVAssetExportSession.determineCompatibility(
                ofExportPreset: presetName,
                with: asset,
                outputFileType: outputFileType
            ) { isCompatible in
                cont.resume(returning: isCompatible)
            }
        }
    }
}

// MARK: - Tool 4: Crop, Rotate & Mirror Engine

enum VideoAspectRatio: String, CaseIterable, Identifiable {
    case original = "原比例"
    case r16x9 = "16:9 橫屏"
    case r9x16 = "9:16 豎屏"
    case r1x1 = "1:1 正方"
    case r4x5 = "4:5 社群"
    var id: String { rawValue }

    var ratio: CGFloat? {
        switch self {
        case .original: return nil
        case .r16x9: return 16.0 / 9.0
        case .r9x16: return 9.0 / 16.0
        case .r1x1: return 1.0
        case .r4x5: return 4.0 / 5.0
        }
    }
}

enum VideoTransformEngine {
    static func export(
        source: URL,
        aspect: VideoAspectRatio,
        rotationDegrees: Int,
        mirrorHorizontal: Bool,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaBoxError.noVideoTrack
        }

        let naturalSize = try await srcVideo.load(.naturalSize)
        let preferredTransform = try await srcVideo.load(.preferredTransform)
        let nominalFPS = try await srcVideo.load(.nominalFrameRate)
        let outFPS = nominalFPS > 0 ? min(60, max(1, Int(nominalFPS.rounded()))) : 30
        let fullRange = CMTimeRange(start: .zero, duration: duration)

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MediaBoxError.compositionFailed
        }
        try vTrack.insertTimeRange(fullRange, of: srcVideo, at: .zero)

        if let srcAudio = try await asset.loadTracks(withMediaType: .audio).first,
           let aTrack = comp.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try? aTrack.insertTimeRange(fullRange, of: srcAudio, at: .zero)
        }

        // Normalize preferredTransform into positive coordinate space
        let rawBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        var t = preferredTransform.concatenating(
            CGAffineTransform(translationX: -rawBounds.minX, y: -rawBounds.minY)
        )
        var orientedSize = CGSize(width: abs(rawBounds.width), height: abs(rawBounds.height))

        // Apply extra user rotation (0, 90, 180, 270)
        let normalizedRot = ((rotationDegrees % 360) + 360) % 360
        switch normalizedRot {
        case 90:
            t = t.concatenating(CGAffineTransform(rotationAngle: .pi / 2))
                .concatenating(CGAffineTransform(translationX: orientedSize.height, y: 0))
            orientedSize = CGSize(width: orientedSize.height, height: orientedSize.width)
        case 180:
            t = t.concatenating(CGAffineTransform(rotationAngle: .pi))
                .concatenating(CGAffineTransform(translationX: orientedSize.width, y: orientedSize.height))
        case 270:
            t = t.concatenating(CGAffineTransform(rotationAngle: -.pi / 2))
                .concatenating(CGAffineTransform(translationX: 0, y: orientedSize.width))
            orientedSize = CGSize(width: orientedSize.height, height: orientedSize.width)
        default:
            break
        }

        // Apply horizontal mirror
        if mirrorHorizontal {
            t = t.concatenating(CGAffineTransform(scaleX: -1, y: 1))
                .concatenating(CGAffineTransform(translationX: orientedSize.width, y: 0))
        }

        // Compute centered crop render size
        var renderSize = orientedSize
        if let targetRatio = aspect.ratio {
            let currentRatio = orientedSize.width / max(1, orientedSize.height)
            if currentRatio > targetRatio {
                renderSize.width = orientedSize.height * targetRatio
            } else {
                renderSize.height = orientedSize.width / targetRatio
            }
            let dx = (orientedSize.width - renderSize.width) / 2.0
            let dy = (orientedSize.height - renderSize.height) / 2.0
            t = t.concatenating(CGAffineTransform(translationX: -dx, y: -dy))
        }

        // Ensure even dimensions for hardware video encoder
        renderSize.width = max(2, floor(renderSize.width / 2) * 2)
        renderSize.height = max(2, floor(renderSize.height / 2) * 2)

        let videoComp = AVMutableVideoComposition()
        videoComp.renderSize = renderSize
        videoComp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(outFPS))

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = fullRange
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        layer.setTransform(t, at: .zero)
        instruction.layerInstructions = [layer]
        videoComp.instructions = [instruction]

        guard let session = AVAssetExportSession(
            asset: comp, presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw MediaBoxError.compositionFailed
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelTransform-\(UUID().uuidString).mp4")
        session.videoComposition = videoComp
        session.shouldOptimizeForNetworkUse = true

        try await ExportRunner.run(session, to: outURL, as: .mp4, onProgress: onProgress)
        return outURL
    }
}

// MARK: - Tool 5: Extract Audio (M4A/WAV) & Animated GIF Engine

enum ExtractOutputMode: String, CaseIterable, Identifiable {
    case m4a = "提取音訊 M4A (AAC)"
    case wav = "無損音訊 WAV (PCM)"
    case gif = "動態圖片 GIF"
    var id: String { rawValue }
}

/// AVFoundation reader/writer objects are not Sendable; they are only touched on one serial queue.
private final class WAVPipe: @unchecked Sendable {
    let reader: AVAssetReaderTrackOutput
    let input: AVAssetWriterInput
    let writer: AVAssetWriter
    init(reader: AVAssetReaderTrackOutput, input: AVAssetWriterInput, writer: AVAssetWriter) {
        self.reader = reader
        self.input = input
        self.writer = writer
    }
}

enum AudioGifExtractEngine {
    static func extractAudio(
        source: URL,
        asWAV: Bool,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard let srcAudio = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaBoxError.noAudioTrack
        }

        if !asWAV {
            let comp = AVMutableComposition()
            guard let aTrack = comp.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw MediaBoxError.compositionFailed
            }
            try aTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcAudio, at: .zero)

            guard let session = AVAssetExportSession(
                asset: comp, presetName: AVAssetExportPresetAppleM4A
            ) else {
                throw MediaBoxError.compositionFailed
            }

            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PixelAudio-\(UUID().uuidString).m4a")

            try await ExportRunner.run(session, to: outURL, as: .m4a, onProgress: onProgress)
            return outURL
        } else {
            // Decode to Linear PCM WAV using AVAssetReader + AVAssetWriter
            let reader = try AVAssetReader(asset: asset)
            let readSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: srcAudio, outputSettings: readSettings)
            guard reader.canAdd(readerOutput) else { throw MediaBoxError.compositionFailed }
            reader.add(readerOutput)

            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PixelAudio-\(UUID().uuidString).wav")
            let writer = try AVAssetWriter(outputURL: outURL, fileType: .wav)
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: readSettings)
            writerInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(writerInput) else { throw MediaBoxError.compositionFailed }
            writer.add(writerInput)

            reader.startReading()
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)

            let totalSec = max(0.1, duration.seconds)
            let pipe = WAVPipe(reader: readerOutput, input: writerInput, writer: writer)
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let queue = DispatchQueue(label: "com.pixelmediabox.wavextract")
                pipe.input.requestMediaDataWhenReady(on: queue) {
                    while pipe.input.isReadyForMoreMediaData {
                        if let sampleBuffer = pipe.reader.copyNextSampleBuffer() {
                            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                            onProgress(min(0.99, max(0, pts / totalSec)))
                            pipe.input.append(sampleBuffer)
                        } else {
                            pipe.input.markAsFinished()
                            pipe.writer.finishWriting {
                                cont.resume()
                            }
                            break
                        }
                    }
                }
            }

            guard writer.status == .completed else {
                throw MediaBoxError.exportFailed(writer.error?.localizedDescription ?? L("WAV 轉檔失敗"))
            }
            onProgress(1.0)
            return outURL
        }
    }

    static func generateGIF(
        source: URL,
        fps: Int,
        maxWidth: CGFloat,
        maxDuration: Double = 15.0,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        let usableSeconds = min(maxDuration, max(0.2, duration.seconds))
        let totalFrames = max(2, Int(usableSeconds * Double(fps)))
        let frameDelay = 1.0 / Double(fps)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: frameDelay * 0.4, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: frameDelay * 0.4, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelMeme-\(UUID().uuidString).gif")
        guard let destination = CGImageDestinationCreateWithURL(
            outURL as CFURL, UTType.gif.identifier as CFString, totalFrames, nil
        ) else {
            throw MediaBoxError.compositionFailed
        }

        let gifProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, gifProperties)

        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime: frameDelay
            ]
        ] as CFDictionary

        var lastImage: CGImage?
        for i in 0..<totalFrames {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: outURL)
                throw CancellationError()
            }
            let time = CMTime(seconds: Double(i) * frameDelay, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil) {
                lastImage = cgImg
            }
            if let img = lastImage {
                CGImageDestinationAddImage(destination, img, frameProperties)
            }
            onProgress(Double(i + 1) / Double(totalFrames))
        }
        guard lastImage != nil else {
            throw MediaBoxError.exportFailed(L("無法從影片擷取畫面"))
        }

        guard CGImageDestinationFinalize(destination) else {
            throw MediaBoxError.exportFailed(L("GIF 封裝失敗"))
        }
        onProgress(1.0)
        return outURL
    }
}
