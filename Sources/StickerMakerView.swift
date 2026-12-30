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
    /// The settings that produced the result on screen; variants are generated from these.
    @State private var resultRequest: StickerRequest?
    @State private var isOneTapping = false
    @State private var oneTapError: String?

    private var selectedStyle: StickerStyle {
        ToolSettings.clampEnum(styleRaw, fallback: .original)
    }

    private var selectedCaptionPos: StickerCaptionPosition {
        ToolSettings.clampEnum(captionPosRaw, fallback: .bottom)
    }

    private var maxStartTime: Double {
        max(0, videoDuration - min(clipDuration, videoDuration))
    }

    private var currentRequest: StickerRequest? {
        videoURL.map {
            StickerRequest(videoURL: $0, startTime: startTime, duration: clipDuration, fps: fps,
                           style: selectedStyle, removeBackground: removeBackground, whiteOutline: whiteOutline,
                           caption: caption, captionPosition: selectedCaptionPos)
        }
    }

    /// Anything that changes what the style thumbnails show.
    private var previewKey: String {
        "\(videoURL?.path ?? "")|\(videoDuration)|\(startTime)|\(clipDuration)|\(removeBackground)|\(whiteOutline)"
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
                    oneTapSection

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
                        isEnabled: !isProcessing && !isOneTapping,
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
        .task(id: previewKey) { await refreshPreviews() }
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
                                            .scaledToFit()
                                    } else {
                                        ZStack {
                                            Color.secondary.opacity(0.15)
                                            ProgressView()
                                        }
                                    }
                                }
                                .frame(width: 64, height: 64)
                                .background(CheckerboardBackground(tileSize: 8))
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
    private var oneTapSection: some View {
        if resultWebP != nil {
            ActionGradientButton(
                title: L("一鍵加入 WhatsApp"),
                icon: "plus.message.fill",
                colors: [.green, .teal],
                isBusy: isOneTapping,
                isEnabled: !isOneTapping && !isProcessing,
                progress: progress
            ) {
                startOneTap()
            }
            Text(L("自動製作 3 張貼圖（原版、回彈、變化版）並開啟 WhatsApp"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if let oneTapError {
            Text(oneTapError).font(.caption).foregroundStyle(.red)
        }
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
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .iosGlass(cornerRadius: 14)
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
            Text(L("貼圖文字（顯示在貼圖上）")).font(.subheadline.bold())
            TextField(L("例如：早安！（選填）"), text: $caption)
                .textFieldStyle(.roundedBorder)
                .doneSubmit()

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
        videoDuration = 0
        styleThumbnails = [:]

        Task {
            let asset = AVURLAsset(url: url)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite {
                videoDuration = dur
                if startTime > maxStartTime { startTime = 0 }
            }
        }
    }

    private func refreshPreviews() async {
        guard videoDuration > 0, let request = currentRequest else { return }
        styleThumbnails = [:]
        do {
            // Wait for the slider to settle before decoding.
            try await Task.sleep(for: .milliseconds(300))
            let work = Task.detached(priority: .userInitiated) {
                try await StickerEngine.stylePreviews(request)
            }
            let previews = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            styleThumbnails = previews
        } catch {
            // Cancelled by a newer change, or the frame could not be read.
        }
    }

    private func startProcessing() {
        guard !isProcessing, !isOneTapping, let request = currentRequest else { return }
        isProcessing = true
        progress = 0
        errorMessage = nil
        statusText = L("正在製作動態貼圖…")
        resultOutputs = nil
        session.beginExport(cancel: cancelProcessing)

        oneTapError = nil

        processingTask = Task {
            do {
                let res = try await StickerEngine.generateSticker(request) { p in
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
                    resultRequest = request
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

    /// Builds the other two variants, saves all three as a new pack and opens WhatsApp.
    private func startOneTap() {
        guard let request = resultRequest, let normal = resultWebP, !isOneTapping else { return }
        oneTapError = nil
        guard StickerPackStore.isWhatsAppInstalled else {
            oneTapError = WhatsAppExportError.notInstalled.localizedDescription
            return
        }
        isOneTapping = true
        progress = 0
        session.beginExport(cancel: cancelProcessing)

        processingTask = Task {
            do {
                let work = Task.detached(priority: .userInitiated) {
                    try await StickerEngine.makeVariants(request) { p in
                        Task { @MainActor in progress = p }
                    }
                }
                let variants = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                try Task.checkCancellation()
                let all = [normal] + variants
                print("[StickerMaker] one-tap sizes: \(all.map { $0.data.count })")
                try packStore.createPack(name: request.caption, stickers: all.map(\.data))
                try packStore.sendToWhatsApp()
                session.markResultHandled()
                HapticFeedback.notify(.success)
            } catch is CancellationError {
                // Cancelled from the busy overlay.
            } catch {
                oneTapError = error.localizedDescription
                HapticFeedback.notify(.error)
            }
            isOneTapping = false
            session.endExport()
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
