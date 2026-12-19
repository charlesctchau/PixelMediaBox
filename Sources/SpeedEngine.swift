import AVFoundation
import CoreVideo
import Foundation
import os

enum AudioMode: String, CaseIterable, Identifiable {
    case keepFast = "保留原聲 (花栗鼠加速)"
    case pitchCorrected = "音調修正 (正常人聲)"
    case mute = "完全靜音 (世界清靜)"
    case customBGM = "匯入背景音樂"
    var id: String { rawValue }
}

// MARK: - Speed range, log-scale slider mapping, and formatting

enum SpeedFormat {
    static let minSpeed: Double = 0.25
    static let maxSpeed: Double = 64.0
    static let slowPresets: [Double] = [0.25, 0.5, 1, 2, 4]
    static let fastPresets: [Double] = [8, 16, 32, 64]

    static let minLog: Double = log2(minSpeed) // -2.0
    static let maxLog: Double = log2(maxSpeed) //  6.0

    /// Clamps and quantizes a speed multiplier into clean values across 0.25x–64x.
    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        let c = min(maxSpeed, max(minSpeed, value))
        if c < 2.0 {
            let stepped = (c * 20.0).rounded() / 20.0
            return min(2.0, max(minSpeed, stepped))
        }
        return min(maxSpeed, max(2.0, c.rounded()))
    }

    static func toSlider(_ speed: Double) -> Double {
        log2(min(maxSpeed, max(minSpeed, speed)))
    }

    static func fromSlider(_ position: Double) -> Double {
        clamp(pow(2.0, position))
    }

    static func matches(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < 0.005
    }

    static func valueString(_ speed: Double) -> String {
        if abs(speed - speed.rounded()) < 0.001 {
            return "\(Int(speed.rounded()))"
        }
        if abs(speed * 10.0 - (speed * 10.0).rounded()) < 0.001 {
            return String(format: "%.1f", speed)
        }
        return String(format: "%.2f", speed)
    }

    static func label(_ speed: Double) -> String {
        "\(valueString(speed))x"
    }

    /// Computes a clean speed multiplier so `sourceDuration / speed <= targetSeconds` when possible.
    static func speedForTarget(sourceDuration: Double, targetSeconds: Double) -> Double? {
        guard sourceDuration > 0, targetSeconds > 0 else { return nil }
        let raw = sourceDuration / targetSeconds
        if raw > maxSpeed { return nil }
        if raw >= 2.0 {
            let s = raw.rounded(.up)
            return s <= maxSpeed ? s : nil
        }
        let stepped = (raw * 20.0).rounded(.up) / 20.0
        return max(minSpeed, min(2.0, stepped))
    }
}

// MARK: - Speed & Reverse Engine

enum SpeedEngine {
    static let maxPitchCorrectedSpeed: Double = 32

    static func export(
        source: URL,
        bgm: URL?,
        speed: Double,
        fps: Int,
        audioMode: AudioMode,
        reverse: Bool = false,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let clampedSpeed = SpeedFormat.clamp(speed)
        if reverse {
            return try await exportReversed(
                source: source,
                speed: clampedSpeed,
                fps: fps,
                onProgress: onProgress
            )
        }

        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard duration.seconds > 0 else {
            throw MediaBoxError.compositionFailed
        }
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
            && clampedSpeed <= maxPitchCorrectedSpeed
        if keepsOriginalAudio,
           let srcAudio = try await asset.loadTracks(withMediaType: .audio).first,
           let aTrack = comp.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try aTrack.insertTimeRange(fullRange, of: srcAudio, at: .zero)
        }

        let targetSeconds = max(0.05, duration.seconds / clampedSpeed)
        let timescale = max(600, duration.timescale)
        let newDuration = CMTime(seconds: targetSeconds, preferredTimescale: timescale)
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
        // Below 1x, use spectral pitch correction so slowed audio keeps natural pitch.
        session.audioTimePitchAlgorithm = (audioMode == .pitchCorrected || clampedSpeed < 1.0) ? .spectral : .varispeed

        try await ExportRunner.run(session, to: outURL, as: .mov, onProgress: onProgress)
        return outURL
    }

    // MARK: - Segmented Reverse Video (AVAssetReader + AVAssetWriter, muted)

    private struct ReversedExportParams: @unchecked Sendable {
        let asset: AVURLAsset
        let srcVideo: AVAssetTrack
        let speed: Double
        let fps: Int
        let durationSeconds: Double
        let transform: CGAffineTransform
        let naturalWidth: Int
        let naturalHeight: Int
        let nominalFrameRate: Double
        let estimatedDataRate: Float
    }

    private static func exportReversed(
        source: URL,
        speed: Double,
        fps: Int,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard duration.seconds > 0 else {
            throw MediaBoxError.compositionFailed
        }
        guard let srcVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaBoxError.noVideoTrack
        }
        let transform = try await srcVideo.load(.preferredTransform)
        let naturalSize = try await srcVideo.load(.naturalSize)
        let nominalFPS = try await srcVideo.load(.nominalFrameRate)
        let dataRate = try await srcVideo.load(.estimatedDataRate)

        let naturalWidth = max(2, Int(naturalSize.width.rounded()) & ~1)
        let naturalHeight = max(2, Int(naturalSize.height.rounded()) & ~1)
        let params = ReversedExportParams(
            asset: asset,
            srcVideo: srcVideo,
            speed: speed,
            fps: fps,
            durationSeconds: duration.seconds,
            transform: transform,
            naturalWidth: naturalWidth,
            naturalHeight: naturalHeight,
            nominalFrameRate: Double(nominalFPS),
            estimatedDataRate: dataRate
        )

        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let outURL = try runReversedBlocking(
                            params: params,
                            isCancelled: { cancelled.withLock { $0 } },
                            onProgress: onProgress
                        )
                        continuation.resume(returning: outURL)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func runReversedBlocking(
        params: ReversedExportParams,
        isCancelled: () -> Bool,
        onProgress: @Sendable (Double) -> Void
    ) throws -> URL {
        let asset = params.asset
        let srcVideo = params.srcVideo

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelSpeedRev-\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: outURL)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)
        let defaultBitrate = max(2_000_000, min(20_000_000, params.naturalWidth * params.naturalHeight * 4))
        let bitrate = params.estimatedDataRate > 500_000
            ? Int(min(Double(params.estimatedDataRate) * 1.15, 25_000_000))
            : defaultBitrate

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: params.naturalWidth,
            AVVideoHeightKey: params.naturalHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: params.fps
            ]
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false
        writerInput.transform = params.transform

        let nv12Format = Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: nv12Format,
            kCVPixelBufferWidthKey as String: params.naturalWidth,
            kCVPixelBufferHeightKey as String: params.naturalHeight
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: adaptorAttrs
        )
        guard writer.canAdd(writerInput) else {
            throw MediaBoxError.compositionFailed
        }
        writer.add(writerInput)
        guard writer.startWriting() else {
            throw MediaBoxError.exportFailed(writer.error?.localizedDescription ?? L("未知錯誤"))
        }
        writer.startSession(atSourceTime: .zero)

        let cleanupAndCancel: () -> Void = {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outURL)
        }

        // Size each reverse segment to keep peak decoded frame memory under ~72 MB.
        let srcFPS = max(15.0, params.nominalFrameRate > 0 ? params.nominalFrameRate : 30.0)
        let bytesPerFrame = Double(params.naturalWidth * params.naturalHeight) * 1.5
        let maxFramesPerSegment = max(8, min(60, Int(72_000_000.0 / max(1.0, bytesPerFrame))))
        let effectiveKeptFPS = min(srcFPS, Double(params.fps) / params.speed)
        let segmentDuration = max(0.25, min(6.0, Double(maxFramesPerSegment) / max(1.0, effectiveKeptFPS)))

        let totalDuration = params.durationSeconds
        let minOutFrameInterval = 1.0 / Double(params.fps)
        let minSrcReadStep = (params.speed / Double(params.fps)) * 0.8

        let readerOutputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: nv12Format
        ]

        var segEnd = totalDuration
        var minProcessedSrcPTS = Double.infinity
        var anchorSrcPTS: Double?
        var lastWrittenOutTime: Double?
        var wroteAnyFrame = false

        while segEnd > 0.0005 {
            if isCancelled() {
                cleanupAndCancel()
                throw CancellationError()
            }

            let segStart = max(0.0, segEnd - segmentDuration)
            let readDur = min(totalDuration - segStart, (segEnd - segStart) + 0.05)

            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: segStart, preferredTimescale: 600),
                duration: CMTime(seconds: max(0.02, readDur), preferredTimescale: 600)
            )
            let trackOutput = AVAssetReaderTrackOutput(track: srcVideo, outputSettings: readerOutputSettings)
            trackOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(trackOutput) else {
                cleanupAndCancel()
                throw MediaBoxError.compositionFailed
            }
            reader.add(trackOutput)
            guard reader.startReading() else {
                cleanupAndCancel()
                throw MediaBoxError.exportFailed(reader.error?.localizedDescription ?? L("未知錯誤"))
            }

            var segmentFrames: [(pts: Double, buffer: CVPixelBuffer)] = []
            var lowestPTSInSegment = Double.infinity
            var lastKeptSrcPTS: Double?

            while true {
                if isCancelled() {
                    reader.cancelReading()
                    cleanupAndCancel()
                    throw CancellationError()
                }
                let done: Bool = autoreleasepool {
                    guard let sample = trackOutput.copyNextSampleBuffer() else { return true }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    guard pts.isFinite else { return false }
                    if pts >= minProcessedSrcPTS - 0.0005 { return false }
                    if pts < lowestPTSInSegment { lowestPTSInSegment = pts }

                    let shouldKeep: Bool
                    if let prev = lastKeptSrcPTS {
                        shouldKeep = (pts - prev) >= minSrcReadStep || pts >= segEnd - 0.04
                    } else {
                        shouldKeep = true
                    }
                    if shouldKeep,
                       let srcBuffer = CMSampleBufferGetImageBuffer(sample),
                       let cloned = clonePixelBuffer(srcBuffer) {
                        segmentFrames.append((pts: pts, buffer: cloned))
                        lastKeptSrcPTS = pts
                    }
                    return false
                }
                if done { break }
            }

            if reader.status == .failed {
                cleanupAndCancel()
                throw MediaBoxError.exportFailed(reader.error?.localizedDescription ?? L("未知錯誤"))
            }
            reader.cancelReading()

            if lowestPTSInSegment < minProcessedSrcPTS {
                minProcessedSrcPTS = lowestPTSInSegment
            }

            let baseProgress = (totalDuration - segEnd) / max(0.001, totalDuration)
            let endProgress = (totalDuration - segStart) / max(0.001, totalDuration)

            // Write this segment's frames in reverse chronological order.
            let frameCount = segmentFrames.count
            for (idx, frame) in segmentFrames.reversed().enumerated() {
                if isCancelled() {
                    cleanupAndCancel()
                    throw CancellationError()
                }
                if anchorSrcPTS == nil {
                    anchorSrcPTS = frame.pts
                }
                let anchor = anchorSrcPTS ?? totalDuration
                let rawOutTime = max(0.0, (anchor - frame.pts) / params.speed)

                if let prevOut = lastWrittenOutTime, rawOutTime < prevOut + minOutFrameInterval - 0.0005 {
                    continue
                }
                let outTime = max(rawOutTime, (lastWrittenOutTime ?? -1.0) + 0.001)

                while !writerInput.isReadyForMoreMediaData {
                    if isCancelled() {
                        cleanupAndCancel()
                        throw CancellationError()
                    }
                    if writer.status == .failed {
                        cleanupAndCancel()
                        throw MediaBoxError.exportFailed(writer.error?.localizedDescription ?? L("未知錯誤"))
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }

                let outCMTime = CMTime(seconds: outTime, preferredTimescale: 600)
                guard adaptor.append(frame.buffer, withPresentationTime: outCMTime) else {
                    cleanupAndCancel()
                    throw MediaBoxError.exportFailed(writer.error?.localizedDescription ?? L("未知錯誤"))
                }
                lastWrittenOutTime = outTime
                wroteAnyFrame = true

                if frameCount > 0 {
                    let frac = Double(idx + 1) / Double(frameCount)
                    onProgress(min(0.98, baseProgress + (endProgress - baseProgress) * frac))
                }
            }

            // Release segment buffers immediately before moving to the previous segment.
            segmentFrames.removeAll(keepingCapacity: false)
            onProgress(min(0.98, endProgress))
            segEnd = segStart
        }

        if isCancelled() {
            cleanupAndCancel()
            throw CancellationError()
        }
        guard wroteAnyFrame else {
            cleanupAndCancel()
            throw MediaBoxError.exportFailed(L("無法從影片擷取畫面"))
        }

        writerInput.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()

        if isCancelled() {
            try? FileManager.default.removeItem(at: outURL)
            throw CancellationError()
        }
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outURL)
            throw MediaBoxError.exportFailed(writer.error?.localizedDescription ?? L("未知錯誤"))
        }

        onProgress(1.0)
        return outURL
    }

    /// Deep-copies a decoded CVPixelBuffer so AVAssetReader can immediately recycle its internal decoder pool.
    private static func clonePixelBuffer(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(src)
        let height = CVPixelBufferGetHeight(src)
        let pixelFormat = CVPixelBufferGetPixelFormatType(src)
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        var dstOpt: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, pixelFormat, attrs as CFDictionary, &dstOpt
        )
        guard status == kCVReturnSuccess, let dst = dstOpt else { return nil }

        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }

        let planeCount = CVPixelBufferGetPlaneCount(src)
        if planeCount > 0 {
            for plane in 0..<planeCount {
                guard let srcBase = CVPixelBufferGetBaseAddressOfPlane(src, plane),
                      let dstBase = CVPixelBufferGetBaseAddressOfPlane(dst, plane) else { continue }
                let srcStride = CVPixelBufferGetBytesPerRowOfPlane(src, plane)
                let dstStride = CVPixelBufferGetBytesPerRowOfPlane(dst, plane)
                let rows = CVPixelBufferGetHeightOfPlane(src, plane)
                let copyBytes = min(srcStride, dstStride)
                for row in 0..<rows {
                    memcpy(dstBase.advanced(by: row * dstStride), srcBase.advanced(by: row * srcStride), copyBytes)
                }
            }
        } else if let srcBase = CVPixelBufferGetBaseAddress(src),
                  let dstBase = CVPixelBufferGetBaseAddress(dst) {
            let srcStride = CVPixelBufferGetBytesPerRow(src)
            let dstStride = CVPixelBufferGetBytesPerRow(dst)
            let copyBytes = min(srcStride, dstStride)
            for row in 0..<height {
                memcpy(dstBase.advanced(by: row * dstStride), srcBase.advanced(by: row * srcStride), copyBytes)
            }
        }

        CVBufferPropagateAttachments(src, dst)
        return dst
    }
}
