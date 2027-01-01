import AVFoundation
import SwiftUI
import UIKit

// MARK: - Live preview state

@MainActor
final class StickerPreviewModel: ObservableObject {
    @Published private(set) var result: StickerEngine.Preview?
    @Published private(set) var thumbnails: [StickerStyle: UIImage] = [:]
    @Published private(set) var isRendering = false
    @Published private(set) var errorMessage: String?

    private let analyzer = StickerAnalyzer()
    private var task: Task<Void, Never>?
    private var thumbnailKey: StickerEngine.ClipKey?

    func reset() {
        task?.cancel()
        result = nil
        thumbnails = [:]
        thumbnailKey = nil
        errorMessage = nil
        isRendering = false
    }

    /// Renders after the settings have been still for 300 ms, dropping any render in progress.
    func update(_ request: StickerRequest, videoDuration: Double) {
        task?.cancel()
        guard videoDuration > 0 else { return }
        isRendering = true
        let changed = Date()
        task = Task { [analyzer] in
            do {
                try await Task.sleep(for: .milliseconds(300))
                let previous = result
                let preview = try await Self.detached {
                    try await StickerEngine.preview(request, videoDuration: videoDuration,
                                                    analyzer: analyzer, previous: previous)
                }
                result = preview
                errorMessage = nil
                isRendering = false
                print("[StickerPreview] \(preview.frames.count) frames in \(Int(Date().timeIntervalSince(changed) * 1000)) ms")

                // Thumbnails come second so they do not delay the preview.
                if thumbnailKey != preview.key {
                    let images = try await Self.detached {
                        try StickerEngine.styleThumbnails(preview.clip, request: request)
                    }
                    thumbnails = images.mapValues { UIImage(cgImage: $0) }
                    thumbnailKey = preview.key
                }
            } catch is CancellationError {
                // A newer change replaced this render.
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                isRendering = false
            }
        }
    }

    private static func detached<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated) { try await work() }
        let value = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        return value
    }
}

// MARK: - Source player limited to the selected range

@MainActor
final class StickerRangePlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var url: URL?

    func loop(_ url: URL, start: Double, duration: Double) {
        stopLooping()
        self.url = url
        player.removeAllItems()
        player.isMuted = true
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                duration: CMTime(seconds: duration, preferredTimescale: 600))
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url), timeRange: range)
        player.play()
    }

    /// Shows one frame while the range is being dragged.
    func scrub(_ url: URL, to time: Double) {
        if looper != nil || url != self.url || player.currentItem == nil {
            stopLooping()
            self.url = url
            player.removeAllItems()
            player.insert(AVPlayerItem(url: url), after: nil)
            player.isMuted = true
        }
        player.pause()
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func pause() { player.pause() }

    private func stopLooping() {
        looper?.disableLooping()
        looper = nil
    }
}

// MARK: - Animated sticker frames

struct StickerAnimationView: View {
    let frames: [CGImage]

    var body: some View {
        let rate = Double(StickerEngine.previewFPS)
        TimelineView(.periodic(from: .now, by: 1 / rate)) { context in
            if !frames.isEmpty {
                let index = Int(context.date.timeIntervalSinceReferenceDate * rate) % frames.count
                Image(decorative: frames[index], scale: 1)
                    .resizable()
                    .scaledToFit()
            }
        }
    }
}

// MARK: - Tappable object highlights

struct StickerObjectPicker: View {
    let image: CGImage
    let grid: LabelGrid
    let kept: Set<UInt8>
    let onToggle: (UInt8) -> Void

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        if let highlight = Self.highlight(grid, kept: kept) {
                            Image(decorative: highlight, scale: 1).resizable()
                        }
                        ForEach(grid.instances, id: \.self) { label in
                            let center = grid.center(of: label)
                            let isKept = kept.contains(label)
                            Button {
                                onToggle(label)
                            } label: {
                                Image(systemName: isKept ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.title2)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, isKept ? .green : .red)
                            }
                            .buttonStyle(.plain)
                            .position(x: center.x * geo.size.width, y: center.y * geo.size.height)
                            .accessibilityLabel(isKept ? L("保留中的物件") : L("已移除的物件"))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { point in
                        if let label = grid.label(atX: point.x / geo.size.width, y: point.y / geo.size.height) {
                            onToggle(label)
                        }
                    }
                }
            }
    }

    /// Green over kept objects, red over removed ones.
    private static func highlight(_ grid: LabelGrid, kept: Set<UInt8>) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: grid.width * grid.height * 4)
        for (i, label) in grid.labels.enumerated() where label != 0 {
            let edge = i % grid.width == 0 || i < grid.width || grid.labels[i - 1] != label
                || grid.labels[i - grid.width] != label
                || (i + 1 < grid.labels.count && grid.labels[i + 1] != label)
                || (i + grid.width < grid.labels.count && grid.labels[i + grid.width] != label)
            let alpha = edge ? 255 : 90
            let (r, g, b) = kept.contains(label) ? (52, 199, 89) : (255, 59, 48)
            pixels[i * 4] = UInt8(r * alpha / 255)
            pixels[i * 4 + 1] = UInt8(g * alpha / 255)
            pixels[i * 4 + 2] = UInt8(b * alpha / 255)
            pixels[i * 4 + 3] = UInt8(alpha)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: grid.width, height: grid.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: grid.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

// MARK: - Pinned preview pane

enum StickerPreviewMode: Hashable {
    case source, sticker
}

struct StickerPreviewPane: View {
    let url: URL
    let start: Double
    let duration: Double
    @Binding var mode: StickerPreviewMode
    let isScrubbing: Bool
    /// The objects tab shows the highlights on the source side.
    let picksObjects: Bool
    @ObservedObject var model: StickerPreviewModel
    let onToggleObject: (UInt8) -> Void

    @StateObject private var player = StickerRangePlayer()
    @State private var showFullScreen = false

    private var showsPicker: Bool {
        mode == .source && picksObjects && !isScrubbing && model.result?.grid != nil
    }

    private var playerKey: String { "\(url.path)|\(start)|\(duration)|\(isScrubbing)|\(mode == .source)|\(showFullScreen)" }

    var body: some View {
        VStack(spacing: 8) {
            Picker("", selection: $mode) {
                Text(L("原片")).tag(StickerPreviewMode.source)
                Text(L("貼圖")).tag(StickerPreviewMode.sticker)
            }
            .pickerStyle(.segmented)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: playerKey, initial: true) { _, _ in updatePlayer() }
        .onDisappear { player.pause() }
        .fullScreenCover(isPresented: $showFullScreen) { fullScreen }
    }

    @ViewBuilder
    private var content: some View {
        if showsPicker, let result = model.result, let grid = result.grid {
            ZStack {
                Color.black
                StickerObjectPicker(image: result.reference, grid: grid, kept: result.kept, onToggle: onToggleObject)
            }
        } else if isScrubbing || mode == .source {
            LoopingPlayerView(player: player.player)
                .contentShape(Rectangle())
                .onTapGesture { showFullScreen = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(L("全螢幕預覽"))
        } else {
            sticker
        }
    }

    private var sticker: some View {
        ZStack {
            CheckerboardBackground(tileSize: 12)
            if let frames = model.result?.frames, !frames.isEmpty {
                StickerAnimationView(frames: frames)
            }
            if let error = model.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red).padding()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            if model.isRendering {
                ProgressView().padding(8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { showFullScreen = true }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(L("全螢幕預覽"))
    }

    private var fullScreen: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Group {
                if mode == .source {
                    LoopingPlayerView(player: player.player)
                } else {
                    ZStack {
                        CheckerboardBackground(tileSize: 16)
                        StickerAnimationView(frames: model.result?.frames ?? [])
                    }
                    .aspectRatio(1, contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button {
                showFullScreen = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.largeTitle)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
            }
            .padding()
            .accessibilityLabel(L("關閉"))
        }
    }

    private func updatePlayer() {
        if isScrubbing {
            player.scrub(url, to: start)
        } else if mode == .source {
            player.loop(url, start: start, duration: duration)
        } else {
            player.pause()
        }
    }
}
