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
    @AppStorage(ToolSettings.stickerOutlineKind) private var outlineKindRaw: String = StickerOutlineKind.white.rawValue
    @AppStorage(ToolSettings.stickerOutlineColor) private var outlineColorHex: Int = 0xFF4D6D
    @AppStorage(ToolSettings.stickerOutlineWidth) private var outlineWidthRaw: String = StickerOutlineThickness.medium.rawValue
    @AppStorage(ToolSettings.stickerCaptionStyle) private var captionStyleRaw: String = StickerCaptionPreset.comic.rawValue
    @AppStorage(ToolSettings.stickerCaptionColor) private var captionColorHex: Int = 0xFFFFFF
    @AppStorage(ToolSettings.stickerCaptionPos) private var captionPosRaw: String = StickerCaptionPosition.bottom.rawValue
    @AppStorage(ToolSettings.stickerCaptionAnimation) private var captionAnimationRaw: String = StickerCaptionAnimation.none.rawValue
    @AppStorage(ToolSettings.stickerRemoveText) private var removeText: Bool = false

    @State private var caption: String = ""
    @State private var selection: InstanceSelection?
    @State private var tab: ControlTab = .clip
    @State private var previewMode: StickerPreviewMode = .sticker
    @State private var isScrubbing = false
    @StateObject private var preview = StickerPreviewModel()
    @StateObject private var fonts = StickerFontStore()

    private enum ControlTab: String, CaseIterable, Identifiable {
        case clip = "片段"
        case style = "風格"
        case outline = "描邊"
        case text = "文字"
        case objects = "物件"

        var id: String { rawValue }
    }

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

    private var outlineKind: StickerOutlineKind { ToolSettings.clampEnum(outlineKindRaw, fallback: .white) }
    private var outlineWidth: StickerOutlineThickness { ToolSettings.clampEnum(outlineWidthRaw, fallback: .medium) }
    private var captionStyle: StickerCaptionPreset { ToolSettings.clampEnum(captionStyleRaw, fallback: .comic) }

    private var captionAnimation: StickerCaptionAnimation {
        ToolSettings.clampEnum(captionAnimationRaw, fallback: .none)
    }

    private var outline: StickerOutline? {
        let color: StickerRGB
        switch outlineKind {
        case .none: return nil
        case .white: color = .white
        case .black: color = .black
        case .color: color = StickerRGB(hex: UInt32(truncatingIfNeeded: outlineColorHex))
        }
        return StickerOutline(color: color, radius: outlineWidth.radius)
    }

    private var maxStartTime: Double {
        max(0, videoDuration - min(clipDuration, videoDuration))
    }

    private var currentRequest: StickerRequest? {
        videoURL.map {
            StickerRequest(
                videoURL: $0, startTime: startTime, duration: clipDuration, fps: fps,
                style: selectedStyle, removeBackground: removeBackground, outline: outline,
                caption: StickerCaption(text: caption, preset: captionStyle,
                                        color: StickerRGB(hex: UInt32(truncatingIfNeeded: captionColorHex)),
                                        position: selectedCaptionPos, animation: captionAnimation,
                                        downloadedFont: fonts.usableName(captionStyle)),
                removeText: removeText, selection: selection)
        }
    }

    /// Everything the live preview depends on; the export frame rate does not affect it.
    private var previewRequest: StickerRequest? {
        var request = currentRequest
        request?.fps = StickerEngine.previewFPS
        return videoDuration > 0 ? request : nil
    }

    var body: some View {
        ToolSplitLayout(pinsMedia: true) {
            previewPane
            controlsPane
        }
        .onChange(of: previewRequest, initial: true) { _, request in
            if let request { preview.update(request, videoDuration: videoDuration) }
        }
        .onChange(of: tab) { old, new in
            // The objects tab picks on the source frame; leaving it returns to the sticker.
            if new == .objects { previewMode = .source } else if old == .objects { previewMode = .sticker }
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
        .onAppear {
            clampStoredSettings()
            fonts.activateRemembered()
            if videoURL == nil, let first = initialURLs.first {
                videoURL = first
                loadVideoMetadata(first)
            }
        }
        .onDisappear {
            processingTask?.cancel()
        }
    }

    // MARK: - Panes

    @ViewBuilder
    private var previewPane: some View {
        if let videoURL {
            StickerPreviewPane(url: videoURL, start: startTime, duration: min(clipDuration, videoDuration), mode: $previewMode,
                               isScrubbing: isScrubbing, picksObjects: tab == .objects && removeBackground,
                               model: preview, onToggleObject: toggleObject)
        } else {
            VStack(spacing: 14) {
                PixelMascotView(height: 72, fps: 6)
                pickerButtons
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var controlsPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    if videoURL != nil {
                        Picker("", selection: $tab) {
                            ForEach(ControlTab.allCases) { item in
                                Text(L(item.rawValue)).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)

                        switch tab {
                        case .clip: clipRangeCard
                        case .style: stylePickerCard
                        case .outline: outlineCard
                        case .text: captionCard
                        case .objects: objectsCard
                        }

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

                        if statusText != nil || errorMessage != nil {
                            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage)
                        }

                        if let resultOutputs {
                            VStack(spacing: 14) {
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
                            }
                            .id("result")
                        }
                    }

                    StickerPackCard(store: packStore, tint: tool.accentColor)

                    if videoURL != nil {
                        pickerButtons
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .onPreferenceChange(ResultShownKey.self) { url in
                guard url != nil else { return }
                withAnimation(.easeInOut) { proxy.scrollTo("result", anchor: .top) }
            }
        }
    }

    private var pickerButtons: some View {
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

            if let videoURL {
                StickerFilmstrip(url: videoURL, videoDuration: videoDuration, length: clipDuration,
                                 start: $startTime, isScrubbing: $isScrubbing, tint: tool.accentColor)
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
                .onChange(of: clipDuration) { _, _ in startTime = min(startTime, maxStartTime) }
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
                                ZStack {
                                    CheckerboardBackground(tileSize: 8)
                                    if let thumb = preview.thumbnails[style] {
                                        Image(uiImage: thumb)
                                            .renderingMode(.original)
                                            .resizable()
                                            .scaledToFit()
                                    } else {
                                        ProgressView()
                                    }
                                }
                                .frame(width: 72, height: 72)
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
            if let error = preview.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private var outlineCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("貼圖描邊")).font(.subheadline.bold())
            Picker("", selection: $outlineKindRaw) {
                ForEach(StickerOutlineKind.allCases) { kind in
                    Text(L(kind.rawValue)).tag(kind.rawValue)
                }
            }
            .pickerStyle(.segmented)

            if outlineKind == .color {
                ColorPicker(L("描邊顏色"), selection: outlineColor, supportsOpacity: false)
                    .font(.subheadline)
            }
            if outlineKind != .none {
                HStack {
                    Text(L("粗細")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $outlineWidthRaw) {
                        ForEach(StickerOutlineThickness.allCases) { width in
                            Text(L(width.rawValue)).tag(width.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }
            if !removeBackground {
                Text(L("描邊需要開啟「AI 自動去背」（在「物件」分頁）。"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private var outlineColor: Binding<Color> {
        Binding {
            let rgb = StickerRGB(hex: UInt32(truncatingIfNeeded: outlineColorHex))
            return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
        } set: { color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            outlineColorHex = Int(StickerRGB(red: red, green: green, blue: blue).hex)
        }
    }

    private var objectsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("AI 自動去背"), isOn: $removeBackground)
                .font(.subheadline)
            if removeBackground {
                Text(objectHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if selection != nil {
                    Button(L("恢復預設（最大的物件）")) { selection = nil }
                        .font(.caption.bold())
                }
                Toggle(L("移除畫面文字"), isOn: $removeText)
                    .font(.subheadline)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private var objectHint: String {
        guard let result = preview.result, !preview.isRendering else { return L("正在偵測物件…") }
        guard let grid = result.grid, !grid.instances.isEmpty else { return L("這個畫面沒有偵測到物件。") }
        return L("在上方預覽點一下物件，即可保留或移除。已偵測到 %@ 個。", String(grid.instances.count))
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

            // Two rows, so the downloadable fonts are not hidden off screen.
            ForEach([false, true], id: \.self) { downloadable in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StickerCaptionPreset.allCases.filter { ($0.downloadName != nil) == downloadable }) { preset in
                            captionStyleChip(preset)
                        }
                    }
                }
            }
            captionFontStatus

            HStack(spacing: 12) {
                ForEach(Array(StickerPalette.captionColors.enumerated()), id: \.offset) { index, rgb in
                    let isSelected = captionColorHex == Int(rgb.hex)
                    Button {
                        HapticFeedback.selection()
                        captionColorHex = Int(rgb.hex)
                    } label: {
                        Circle()
                            .fill(Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().stroke(isSelected ? tool.accentColor : .clear, lineWidth: 2.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("文字顏色 %@", String(index + 1)))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Text(L("文字動畫")).font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $captionAnimationRaw) {
                ForEach(StickerCaptionAnimation.allCases) { animation in
                    Text(L(animation.rawValue)).tag(animation.rawValue)
                }
            }
            .pickerStyle(.segmented)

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
        .padding(14)
        .iosGlass(cornerRadius: 18)
    }

    private func captionStyleChip(_ preset: StickerCaptionPreset) -> some View {
        let isSelected = captionStyle == preset
        let state = preset.downloadName.map(fonts.state)
        return Button {
            HapticFeedback.selection()
            captionStyleRaw = preset.rawValue
            if let name = preset.downloadName { fonts.fetch(name) }
        } label: {
            HStack(spacing: 4) {
                Text(L(preset.rawValue))
                    .font(Font(CaptionPainter.font(preset, size: 15, downloaded: fonts.usableName(preset))))
                    .italic(preset == .comic)
                switch state {
                case .notDownloaded, .failed:
                    Image(systemName: "arrow.down.circle").font(.caption)
                case .downloading(let fraction):
                    ProgressView(value: fraction)
                        .progressViewStyle(.circular)
                        .controlSize(.mini)
                case .ready, nil:
                    EmptyView()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isSelected ? tool.accentColor.opacity(0.3) : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var captionFontStatus: some View {
        if let name = captionStyle.downloadName {
            switch fonts.state(name) {
            case .downloading(let fraction):
                ProgressView(value: fraction) {
                    Text(L("正在下載字型… %@%", String(Int(fraction * 100)))).font(.caption2)
                }
            case .failed:
                Button(L("字型下載失敗，暫時使用蘋方字體。點一下重試")) { fonts.fetch(name) }
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .notDownloaded:
                Button(L("此字型需要下載，點一下下載")) { fonts.fetch(name) }
                    .font(.caption)
            case .ready:
                EmptyView()
            }
        }
    }

    // MARK: - Actions

    private func clampStoredSettings() {
        clipDuration = ToolSettings.clampOption(clipDuration, allowed: [1.0, 2.0, 3.0], fallback: 2.0)
        fps = ToolSettings.clampOption(fps, allowed: [10, 12, 15], fallback: 12)
        styleRaw = selectedStyle.rawValue
        captionPosRaw = selectedCaptionPos.rawValue
        outlineKindRaw = outlineKind.rawValue
        outlineWidthRaw = outlineWidth.rawValue
        captionStyleRaw = captionStyle.rawValue
        captionAnimationRaw = captionAnimation.rawValue
    }

    /// Keeps or removes one detected object. The last kept object cannot be removed.
    private func toggleObject(_ label: UInt8) {
        guard let result = preview.result, let grid = result.grid, !preview.isRendering else { return }
        var kept = result.kept
        if kept.remove(label) == nil { kept.insert(label) }
        guard !kept.isEmpty else {
            HapticFeedback.notify(.warning)
            return
        }
        HapticFeedback.selection()
        selection = InstanceSelection(grid: grid, kept: kept)
    }

    private func loadVideoMetadata(_ url: URL) {
        resultOutputs = nil
        resultMessage = nil
        errorMessage = nil
        statusText = nil
        startTime = 0
        videoDuration = 0
        selection = nil
        preview.reset()

        Task {
            let asset = AVURLAsset(url: url)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite {
                videoDuration = dur
                if startTime > maxStartTime { startTime = 0 }
            }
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
                try packStore.createPack(name: request.caption.text, stickers: all.map(\.data))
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
