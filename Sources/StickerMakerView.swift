import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 10. Animated Sticker Factory Workspace

struct StickerMakerWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []

    @EnvironmentObject private var session: WorkspaceSession
    @State private var selectedItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var videoURL: URL?
    @State private var videoDuration: Double = 0
    @State private var startTime: Double = 0

    @AppStorage(ToolSettings.stickerDuration) private var clipDuration: Double = 2.0
    @AppStorage(ToolSettings.stickerFPS) private var fps: Int = 12
    @AppStorage(ToolSettings.stickerStyle) private var styleRaw: String = StickerStyle.original.rawValue
    @AppStorage(ToolSettings.stickerRemoveBG) private var removeBackground: Bool = true
    @AppStorage(ToolSettings.stickerOutline) private var whiteOutline: Bool = true
    @AppStorage(ToolSettings.stickerCaptionPos) private var captionPosRaw: String = StickerCaptionPosition.bottom.rawValue

    @State private var caption: String = ""
    @State private var styleThumbnails: [StickerStyle: UIImage] = [:]

    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var processingTask: Task<Void, Never>?
    @State private var statusText: String?
    @State private var errorMessage: String?

    @State private var resultOutputs: [URL]?
    @State private var resultMessage: String?

    @StateObject private var packStore = StickerPackStore()
    @State private var resultWebP: FittedAnimation?
    @State private var addedToPack = false
    @State private var subjectMissing = false

    private var selectedStyle: StickerStyle {
        ToolSettings.clampEnum(styleRaw, fallback: .original)
    }

    private var selectedCaptionPos: StickerCaptionPosition {
        ToolSettings.clampEnum(captionPosRaw, fallback: .bottom)
    }

    private var maxStartTime: Double {
        max(0, videoDuration - min(clipDuration, videoDuration))
    }

    var body: some View {
        ToolSplitLayout {
            // Left / Top Media Pane
            VStack(spacing: 14) {
                if let url = videoURL {
                    LivePreviewCard(
                        url: url,
                        label: L("原片預覽")
                    )
                }

                if statusText != nil || errorMessage != nil {
                    StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage)
                }

                if let resultOutputs {
                    ResultReviewCard(
                        message: resultMessage,
                        outputs: resultOutputs,
                        onDiscard: {
                            self.resultOutputs = nil
                            self.resultMessage = nil
                        }
                    )

                    addToPackSection
                    StickerPackCard(store: packStore, tint: tool.accentColor)
                }
            }
            .toolMediaPane()

            // Right / Bottom Controls Pane
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                        HStack(spacing: 6) {
                            Image(systemName: "photo.on.rectangle")
                            Text(videoURL == nil ? L("從相簿選擇影片") : L("更換影片"))
                        }
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .iosGlass(cornerRadius: 14, tint: tool.accentColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showFileImporter = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                            Text(L("從檔案選擇"))
                        }
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .iosGlass(cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
                .onChange(of: selectedItem) { _, item in
                    guard let item else { return }
                    Task {
                        if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                            await MainActor.run {
                                videoURL = movie.url
                                loadVideoMetadata(movie.url)
                            }
                        }
                    }
                }
                .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie]) { result in
                    if case .success(let url) = result {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let dest = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension(url.pathExtension.isEmpty ? "mov" : url.pathExtension)
                        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                            videoURL = dest
                            loadVideoMetadata(dest)
                        }
                    }
                }

                if videoURL != nil {
                    clipRangeCard
                    stylePickerCard
                    optionsCard
                    captionCard

                    ActionGradientButton(
                        title: L("製作動態貼圖"),
                        icon: "sparkles",
                        colors: [tool.accentColor, .purple],
                        isBusy: isProcessing,
                        isEnabled: !isProcessing,
                        progress: progress
                    ) {
                        startProcessing()
                    }
                }

                if resultOutputs == nil {
                    StickerPackCard(store: packStore, tint: tool.accentColor)
                }
            }
        }
        .onAppear {
            clampStoredSettings()
            if videoURL == nil, let first = initialURLs.first {
                videoURL = first
                loadVideoMetadata(first)
            }
        }
        .onDisappear {
            processingTask?.cancel()
        }
    }

    // MARK: - Control Cards

    private var clipRangeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("片段範圍")).font(.subheadline.bold())
                Spacer()
                Text(String(format: "%.1fs – %.1fs", startTime, min(videoDuration, startTime + clipDuration)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if maxStartTime > 0.05 {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("開始時間")).font(.caption).foregroundStyle(.secondary)
                    Slider(value: $startTime, in: 0...maxStartTime, step: 0.1)
                }
            }

            HStack {
                Text(L("貼圖長度")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $clipDuration) {
                    Text("1s").tag(1.0)
                    Text("2s").tag(2.0)
                    Text("3s").tag(3.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }

            HStack {
                Text(L("幀率 (FPS)")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $fps) {
                    Text("10").tag(10)
                    Text("12").tag(12)
                    Text("15").tag(15)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private var stylePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("貼圖風格")).font(.subheadline.bold())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StickerStyle.allCases) { style in
                        let isSelected = selectedStyle == style
                        Button {
                            HapticFeedback.selection()
                            styleRaw = style.rawValue
                        } label: {
                            VStack(spacing: 6) {
                                Group {
                                    if let thumb = styleThumbnails[style] {
                                        Image(uiImage: thumb)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Color.secondary.opacity(0.15)
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(isSelected ? tool.accentColor : Color.clear, lineWidth: 2.5)
                                )

                                Text(L(style.rawValue))
                                    .font(.caption2.bold())
                                    .foregroundStyle(isSelected ? tool.accentColor : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private var optionsCard: some View {
        VStack(spacing: 10) {
            Toggle(L("AI 自動去背"), isOn: $removeBackground)
                .font(.subheadline)
            if removeBackground {
                Toggle(L("貼圖白色描邊"), isOn: $whiteOutline)
                    .font(.subheadline)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    @ViewBuilder
    private var addToPackSection: some View {
        if subjectMissing {
            Text(L("找不到主體，這張貼圖沒有去背。"))
                .font(.caption)
                .foregroundStyle(.orange)
        }
        if let webp = resultWebP {
            Button {
                do {
                    try packStore.add(webp.data)
                    addedToPack = true
                    HapticFeedback.notify(.success)
                } catch {
                    errorMessage = error.localizedDescription
                    statusText = error.localizedDescription
                }
            } label: {
                Label(addedToPack ? L("已加入貼圖包") : L("加入貼圖包"),
                      systemImage: addedToPack ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .iosGlass(cornerRadius: 14, tint: tool.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(addedToPack || packStore.isFull)
        } else {
            Text(L("畫面太複雜，WhatsApp 貼圖無法壓到 500 KB。請縮短長度或開啟去背。"))
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var captionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("貼圖文字（選填）")).font(.subheadline.bold())
            TextField(L("輸入簡短文字…"), text: $caption)
                .textFieldStyle(.roundedBorder)

            if !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack {
                    Text(L("文字位置")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $captionPosRaw) {
                        ForEach(StickerCaptionPosition.allCases) { pos in
                            Text(L(pos.rawValue)).tag(pos.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    // MARK: - Actions

    private func clampStoredSettings() {
        clipDuration = ToolSettings.clampOption(clipDuration, allowed: [1.0, 2.0, 3.0], fallback: 2.0)
        fps = ToolSettings.clampOption(fps, allowed: [10, 12, 15], fallback: 12)
        styleRaw = selectedStyle.rawValue
        captionPosRaw = selectedCaptionPos.rawValue
    }

    private func loadVideoMetadata(_ url: URL) {
        resultOutputs = nil
        resultMessage = nil
        errorMessage = nil
        statusText = nil
        startTime = 0

        Task {
            let asset = AVURLAsset(url: url)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite {
                await MainActor.run {
                    videoDuration = dur
                    if startTime > maxStartTime { startTime = 0 }
                }
            }
            // Generate live style thumbnails from the first frame.
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 180, height: 180)
            if let cg = try? await gen.image(at: .zero).image {
                var thumbs: [StickerStyle: UIImage] = [:]
                for style in StickerStyle.allCases {
                    thumbs[style] = StickerEngine.stylePreviewThumbnail(from: cg, style: style)
                }
                await MainActor.run {
                    styleThumbnails = thumbs
                }
            }
        }
    }

    private func startProcessing() {
        guard let videoURL, !isProcessing else { return }
        isProcessing = true
        progress = 0
        errorMessage = nil
        statusText = L("正在製作動態貼圖…")
        resultOutputs = nil
        session.beginExport(cancel: cancelProcessing)

        let chosenStart = startTime
        let chosenDuration = clipDuration
        let chosenFPS = fps
        let chosenStyle = selectedStyle
        let chosenRemoveBG = removeBackground
        let chosenOutline = whiteOutline
        let chosenCaption = caption
        let chosenCaptionPos = selectedCaptionPos

        processingTask = Task {
            do {
                let res = try await StickerEngine.generateSticker(
                    from: videoURL,
                    startTime: chosenStart,
                    duration: chosenDuration,
                    fps: chosenFPS,
                    style: chosenStyle,
                    removeBackground: chosenRemoveBG,
                    whiteOutline: chosenOutline,
                    caption: chosenCaption,
                    captionPosition: chosenCaptionPos
                ) { p in
                    Task { @MainActor in progress = p }
                }
                await MainActor.run {
                    isProcessing = false
                    session.endExport()
                    let summary = [
                        L("貼圖完成！（512×512）"),
                        res.webp.map { describe("WebP", $0) },
                        describe("APNG", res.apng),
                        "GIF \(res.gifSizeBytes / 1024) KB・\(res.gifFPS) fps"
                    ].compactMap { $0 }.joined(separator: "\n")
                    resultWebP = res.webp
                    addedToPack = false
                    subjectMissing = res.subjectMissing
                    statusText = summary
                    resultMessage = summary
                    resultOutputs = [res.apngURL, res.gifURL]
                    session.registerResult(outputs: [res.apngURL, res.gifURL], canSaveToPhotos: true) {
                        self.resultOutputs = nil
                        self.resultMessage = nil
                    }
                    HapticFeedback.notify(.success)
                }
            } catch is CancellationError {
                await MainActor.run {
                    isProcessing = false
                    session.endExport()
                    statusText = L("已取消")
                }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    session.endExport()
                    errorMessage = error.localizedDescription
                    statusText = error.localizedDescription
                    HapticFeedback.notify(.error)
                }
            }
        }
    }

    /// "WebP 412 KB・8 fps・64 colors", showing the frame rate actually used.
    private func describe(_ format: String, _ animation: FittedAnimation) -> String {
        var text = "\(format) \(animation.data.count / 1024) KB・\(animation.fps) fps"
        if let colors = animation.colors {
            text += "・" + L("%@ 色", String(colors))
        }
        return text
    }

    private func cancelProcessing() {
        processingTask?.cancel()
        processingTask = nil
    }
}
