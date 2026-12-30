import AVFoundation
import PhotosUI
import UIKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tool 1: Timelapse & Speed Workspace

struct SpeedWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedItem: PhotosPickerItem?
    @State private var didLoadInitial = false
    @State private var sourceURL: URL?
    @State private var isLoadingPick = false
    @State private var elapsedSeconds = 0
    @State private var sourceDuration: Double?
    @State private var sourceNominalFPS: Double?
    @State private var bgmURL: URL?
    @State private var showBGMImporter = false

    @AppStorage(ToolSettings.speedMultiplier) private var speedMultiplier: Double = 8.0
    @AppStorage(ToolSettings.speedFPS) private var targetFPS: Int = 30
    @AppStorage(ToolSettings.speedAudioMode) private var audioModeRaw: String = AudioMode.pitchCorrected.rawValue
    @AppStorage(ToolSettings.speedLockedTarget) private var lockedTarget: Int = 0
    @AppStorage(ToolSettings.speedReverse) private var isReversed: Bool = false

    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var audioMode: AudioMode {
        get { ToolSettings.clampEnum(audioModeRaw, fallback: .pitchCorrected) }
    }

    private var canExport: Bool {
        guard sourceURL != nil, !isExporting else { return false }
        if !isReversed && audioMode == .customBGM { return bgmURL != nil }
        return true
    }

    private var logSpeedBinding: Binding<Double> {
        Binding(
            get: { SpeedFormat.toSlider(speedMultiplier) },
            set: { newPos in
                speedMultiplier = SpeedFormat.fromSlider(newPos)
                lockedTarget = 0
            }
        )
    }

    private var showSlowMoFPSHint: Bool {
        guard speedMultiplier < 1.0, let fps = sourceNominalFPS, fps > 0 else { return false }
        return fps <= 60.5
    }

    private var outputDurationText: String? {
        guard let d = sourceDuration else { return nil }
        return String(format: L("原片 %.1f 秒 → 輸出約 %.1f 秒"), d, d / max(SpeedFormat.minSpeed, speedMultiplier))
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: sourceURL != nil,
                        emptyText: L("點擊從相簿選擇影片（免上傳直讀）"),
                        loadedText: L("已載入影片！可重新點擊更換"),
                        detailText: errorMessage != nil && sourceURL == nil ? errorMessage : outputDurationText,
                        accent: tool.accentColor,
                        isLoading: isLoadingPick
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isExporting)   // keep colours while busy

                PickFromFilesButton(
                    contentTypes: [.movie, .video],
                    allowsMultiple: false,
                    accent: tool.accentColor,
                    isDisabled: isExporting || isLoadingPick
                ) { urls in
                    guard let first = urls.first else { return }
                    Task { await loadVideoURL(first) }
                } onError: { msg in
                    errorMessage = msg
                }

                if let out = outputURL, isVideoFile(out) {
                    LivePreviewCard(url: out, isResult: true)
                } else if outputURL == nil, let sourceURL {
                    LivePreviewCard(url: sourceURL, rate: speedMultiplier, label: L("加速效果預覽"))
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("速度倍率")).font(.headline)
                    Spacer()
                    Text(SpeedFormat.label(speedMultiplier))
                        .font(.system(.title3, design: .monospaced)).bold()
                        .foregroundStyle(.orange)
                }

                VStack(spacing: 4) {
                    Slider(value: logSpeedBinding, in: SpeedFormat.minLog...SpeedFormat.maxLog).tint(.orange)
                    HStack {
                        Text("0.25x")
                        Spacer()
                        Text("1x")
                        Spacer()
                        Text("4x")
                        Spacer()
                        Text("16x")
                        Spacer()
                        Text("64x")
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    presetRow(SpeedFormat.slowPresets)
                    presetRow(SpeedFormat.fastPresets)
                }

                if showSlowMoFPSHint {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text(L("一般影片慢放會略顯卡頓，用 iPhone 慢動作（120/240fps）拍攝效果最好"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                PredictedDurationPanel(
                    sourceDuration: sourceDuration,
                    speed: $speedMultiplier,
                    lockedTarget: $lockedTarget
                )

                Divider()
                Toggle(isOn: $isReversed) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(L("倒轉播放"), systemImage: "backward.fill")
                            .font(.headline)
                        Text(L("可與慢動作或加速同時使用（倒轉時會自動靜音）"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.orange)
                .onChange(of: isReversed) { _, _ in HapticFeedback.selection() }

                Divider()
                Text(L("音軌處理模式")).font(.headline)

                if isReversed {
                    Text(L("倒轉播放時音軌會自動靜音。"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                VStack(spacing: 8) {
                    ForEach(AudioMode.allCases) { mode in
                        Button {
                            audioModeRaw = mode.rawValue
                            HapticFeedback.selection()
                        } label: {
                            HStack {
                                Image(systemName: audioMode == mode ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(audioMode == mode ? .orange : .secondary)
                                Text(L(mode.rawValue)).font(.subheadline)
                                Spacer()
                            }
                            .padding(10)
                            .background(audioMode == mode ? Color.orange.opacity(0.18) : Color.glassRowFill(for: colorScheme))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }

                    if !isReversed && (audioMode == .pitchCorrected || audioMode == .keepFast) && speedMultiplier > SpeedEngine.maxPitchCorrectedSpeed {
                        Text(L("原聲最高支援 32x，超過時輸出會自動靜音。"))
                            .font(.caption).foregroundStyle(.orange)
                    }

                    if !isReversed && audioMode == .customBGM {
                        Button { showBGMImporter = true } label: {
                            Label(bgmURL?.lastPathComponent ?? L("選擇音樂檔案…"), systemImage: "music.note")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                                .padding(10)
                                .background(Color.purple.opacity(0.18))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .opacity(isReversed ? 0.45 : 1.0)
                .allowsHitTesting(!isReversed)

                Divider()
                HStack {
                    Text(L("輸出幀率 (FPS)")).font(.headline)
                    Spacer()
                    Picker("FPS", selection: $targetFPS) {
                        Text("24 fps").tag(24)
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? (progress < 0.01 ? L("準備中… 已過 %@ 秒", "\(elapsedSeconds)") : L("處理中 %@% ・ 已過 %@ 秒", "\(Int(progress * 100))", "\(elapsedSeconds)")) : L("啟動本機硬體加速輸出"),
                icon: isReversed ? "backward.fill" : "cpu.fill",
                colors: [.orange, .pink],
                isBusy: isExporting,
                isEnabled: canExport,
                progress: progress
            ) {
                startExport()
            }

        }
        .onAppear { clampSettings() }
        .task {
            guard !didLoadInitial, let first = initialURLs.first else { return }
            didLoadInitial = true
            clampSettings()
            await loadVideoURL(first)
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .fileImporter(isPresented: $showBGMImporter, allowedContentTypes: [.audio]) { result in
            importBGM(result)
        }
    }

    private func presetRow(_ presets: [Double]) -> some View {
        HStack(spacing: 8) {
            ForEach(presets, id: \.self) { preset in
                let isSelected = SpeedFormat.matches(speedMultiplier, preset)
                Button(SpeedFormat.label(preset)) {
                    speedMultiplier = preset
                    lockedTarget = 0
                    HapticFeedback.selection()
                }
                .font(.system(.caption, design: .monospaced)).bold()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isSelected ? Color.orange.opacity(0.35) : Color.glassChipFill(for: colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .buttonStyle(.plain)
            }
        }
    }

    private func clampSettings() {
        speedMultiplier = SpeedFormat.clamp(speedMultiplier)
        targetFPS = ToolSettings.clampOption(targetFPS, allowed: [24, 30, 60], fallback: 30)
        audioModeRaw = ToolSettings.clampEnum(audioModeRaw, fallback: AudioMode.pitchCorrected).rawValue
        lockedTarget = ToolSettings.clampOption(lockedTarget, allowed: [0, 15, 30, 60, 90], fallback: 0)
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        isLoadingPick = true
        defer {
            isLoadingPick = false
            selectedItem = nil   // lets the same video be picked again
        }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                errorMessage = L("無法讀取這支影片")
                return
            }
            if let old = sourceURL { try? FileManager.default.removeItem(at: old) }
            await loadVideoURL(movie.url)
        } catch {
            errorMessage = L("讀取失敗：%@", "\(error.localizedDescription)")
        }
    }

    private func loadVideoURL(_ url: URL) async {
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        if let old = sourceURL, old != url { try? FileManager.default.removeItem(at: old) }
        sourceURL = url
        do {
            let asset = AVURLAsset(url: url)
            let d = try await asset.load(.duration)
            sourceDuration = d.seconds
            if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                let nominal = try await vTrack.load(.nominalFrameRate)
                sourceNominalFPS = nominal > 0 ? Double(nominal) : nil
            } else {
                sourceNominalFPS = nil
            }
            if lockedTarget > 0, d.seconds > 0,
               let needed = SpeedFormat.speedForTarget(sourceDuration: d.seconds, targetSeconds: Double(lockedTarget)) {
                speedMultiplier = needed
            }
        } catch {
            errorMessage = L("讀取失敗：%@", "\(error.localizedDescription)")
        }
    }

    private func importBGM(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("bgm-\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            bgmURL = dest
        } catch {
            errorMessage = L("無法讀取音樂檔：%@", "\(error.localizedDescription)")
        }
    }

    private func startExport() {
        guard let src = sourceURL else { return }
        isExporting = true
        elapsedSeconds = 0
        UIApplication.shared.isIdleTimerDisabled = true   // screen lock would pause the export
        let t0 = Date()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                elapsedSeconds = Int(Date().timeIntervalSince(t0))
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        let speed = speedMultiplier, fps = targetFPS, mode = audioMode, bgm = bgmURL, reverse = isReversed

        let task = Task {
            do {
                let out = try await SpeedEngine.export(
                    source: src, bgm: bgm, speed: speed, fps: fps, audioMode: mode, reverse: reverse
                ) { p in
                    Task { @MainActor in progress = p }
                }
                outputURL = out
                resultMessage = L("完成（%@），請預覽後選擇儲存", "\(FormatHelper.fileSizeString(url: out))")
                HapticFeedback.notify(.success)
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
                HapticFeedback.notify(.error)
            }
            ticker.cancel()
            isExporting = false
            exportTask = nil
            session.endExport()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        exportTask = task
        session.beginExport {
            ticker.cancel()
            task.cancel()
        }
    }
}

// MARK: - Tool 2: Lossless Trim & Merge Workspace

struct TrimMergeWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var didLoadInitial = false
    @State private var clips: [VideoClipSegment] = []
    @State private var fillFrame = false
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var totalOutputSeconds: Double {
        clips.reduce(0) { $0 + max(0.1, $1.trimEnd - $1.trimStart) }
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItems, maxSelectionCount: 10, matching: .videos, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: !clips.isEmpty,
                        emptyText: L("選擇 1~10 支影片進行裁切或合併"),
                        loadedText: L("已加入 %@ 段影片（點擊可新增更多）", "\(clips.count)"),
                        detailText: clips.isEmpty ? nil : String(format: L("預估合併總長：%.1f 秒"), totalOutputSeconds),
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isExporting)   // keep colours while busy

                PickFromFilesButton(
                    contentTypes: [.movie, .video],
                    allowsMultiple: true,
                    accent: tool.accentColor,
                    isDisabled: isExporting
                ) { urls in
                    Task { await appendClipURLs(urls) }
                } onError: { msg in
                    errorMessage = msg
                }

                if let out = outputURL, isVideoFile(out) {
                    LivePreviewCard(url: out, isResult: true)
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            if !clips.isEmpty {
                VStack(spacing: 12) {
                    ForEach($clips) { $clip in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(clip.name)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    clips.removeAll { $0.id == clip.id }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.red)
                                }
                            }

                            Text(String(format: L("片段區間：%.1fs ~ %.1fs (總長 %.1fs)"), clip.trimStart, clip.trimEnd, clip.duration))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack {
                                Text(L("起點")).font(.caption2)
                                Slider(
                                    value: $clip.trimStart,
                                    in: 0...max(0.1, clip.trimEnd - 0.2)
                                )
                                .tint(.pink)
                            }
                            HStack {
                                Text(L("終點")).font(.caption2)
                                Slider(
                                    value: $clip.trimEnd,
                                    in: min(clip.duration, clip.trimStart + 0.2)...max(0.2, clip.duration)
                                )
                                .tint(.pink)
                            }
                        }
                        .padding(12)
                        .background(Color.glassChipFill(for: colorScheme))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(14)
                .iosGlass(cornerRadius: 22)
            }

            if clips.count > 1 {
                Toggle(isOn: $fillFrame) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("方向不同時填滿畫面")).font(.subheadline.bold())
                        Text(fillFrame ? L("放大並裁掉多出部分（無黑邊）") : L("完整保留畫面（直/橫混合會有黑邊）"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.pink)
                .padding(14)
                .iosGlass(cornerRadius: 18)
            }

            ActionGradientButton(
                title: isExporting ? L("剪輯合成中 %@%", "\(Int(progress * 100))") : (clips.count > 1 ? L("開始合併（會重新編碼）") : L("開始光速裁切")),
                icon: "scissors",
                colors: [.pink, .orange],
                isBusy: isExporting,
                isEnabled: !clips.isEmpty && !isExporting,
                progress: progress
            ) {
                startExport()
            }

        }
        .task {
            guard !didLoadInitial, !initialURLs.isEmpty else { return }
            didLoadInitial = true
            await appendClipURLs(initialURLs)
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await appendClips(items) }
        }
    }

    private func appendClips(_ items: [PhotosPickerItem]) async {
        errorMessage = nil
        resultMessage = nil
        var urls: [URL] = []
        for item in items {
            if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                urls.append(movie.url)
            }
        }
        await appendClipURLs(urls)
        selectedItems = []
    }

    private func appendClipURLs(_ urls: [URL]) async {
        errorMessage = nil
        resultMessage = nil
        for url in urls {
            let d = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 1.0
            let seg = VideoClipSegment(
                url: url,
                name: L("片段 #%@", "\(clips.count + 1)"),
                duration: max(0.2, d),
                trimStart: 0,
                trimEnd: max(0.2, d)
            )
            clips.append(seg)
        }
    }

    private func startExport() {
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        let snapshot = clips
        let fill = fillFrame

        let task = Task {
            do {
                let out = try await TrimMergeEngine.export(clips: snapshot, fill: fill) { p in
                    Task { @MainActor in progress = p }
                }
                outputURL = out
                resultMessage = L("完成（%@），請預覽後選擇儲存", "\(FormatHelper.fileSizeString(url: out))")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 3: Video Compression Workspace

struct VideoCompressWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedItem: PhotosPickerItem?
    @State private var didLoadInitial = false
    @State private var sourceURL: URL?
    @State private var originalSizeBytes: Int64 = 0
    @AppStorage(ToolSettings.compressCodec) private var codecRaw: String = VideoCodecOption.hevc.rawValue
    @AppStorage(ToolSettings.compressPreset) private var qualityRaw: String = VideoQualityPreset.balanced.rawValue

    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var codec: VideoCodecOption {
        ToolSettings.clampEnum(codecRaw, fallback: .hevc)
    }

    private var quality: VideoQualityPreset {
        ToolSettings.clampEnum(qualityRaw, fallback: .balanced)
    }

    private var estimateText: String? {
        guard originalSizeBytes > 0 else { return nil }
        let origStr = ByteCountFormatter.string(fromByteCount: originalSizeBytes, countStyle: .file)
        let estBytes = Int64(Double(originalSizeBytes) * quality.estimatedFactor * (codec == .hevc ? 0.8 : 1.0))
        let estStr = ByteCountFormatter.string(fromByteCount: estBytes, countStyle: .file)
        return L("原始大小：%@ → 預估壓縮後約 %@", "\(origStr)", "\(estStr)")
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: sourceURL != nil,
                        emptyText: L("從相簿選擇需要瘦身的影片"),
                        loadedText: L("已載入影片！點擊可更換"),
                        detailText: estimateText,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isExporting)   // keep colours while busy

                PickFromFilesButton(
                    contentTypes: [.movie, .video],
                    allowsMultiple: false,
                    accent: tool.accentColor,
                    isDisabled: isExporting
                ) { urls in
                    guard let first = urls.first else { return }
                    loadVideoURL(first)
                } onError: { msg in
                    errorMessage = msg
                }

                if let out = outputURL, isVideoFile(out) {
                    LivePreviewCard(url: out, isResult: true)
                } else if outputURL == nil, let sourceURL {
                    LivePreviewCard(url: sourceURL, label: L("原片預覽"))
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                Text(L("視訊編碼格式")).font(.headline)
                ForEach(VideoCodecOption.allCases) { opt in
                    Button { codecRaw = opt.rawValue } label: {
                        HStack {
                            Image(systemName: codec == opt ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(codec == opt ? .green : .secondary)
                            Text(L(opt.rawValue)).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(codec == opt ? Color.green.opacity(0.18) : Color.glassRowFill(for: colorScheme))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                Text(L("壓縮目標畫質")).font(.headline)
                ForEach(VideoQualityPreset.allCases) { preset in
                    Button { qualityRaw = preset.rawValue } label: {
                        HStack {
                            Image(systemName: quality == preset ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(quality == preset ? .green : .secondary)
                            Text(L(preset.rawValue)).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(quality == preset ? Color.green.opacity(0.18) : Color.glassRowFill(for: colorScheme))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? L("硬體壓縮中 %@%", "\(Int(progress * 100))") : L("開始壓縮"),
                icon: "arrow.down.right.and.arrow.up.left",
                colors: [.green, .mint],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startCompress()
            }

        }
        .onAppear {
            codecRaw = ToolSettings.clampEnum(codecRaw, fallback: VideoCodecOption.hevc).rawValue
            qualityRaw = ToolSettings.clampEnum(qualityRaw, fallback: VideoQualityPreset.balanced).rawValue
        }
        .task {
            guard !didLoadInitial, let first = initialURLs.first else { return }
            didLoadInitial = true
            loadVideoURL(first)
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task { await loadVideo(item) }
        }
    }

    private func loadVideo(_ item: PhotosPickerItem) async {
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
            loadVideoURL(movie.url)
        }
    }

    private func loadVideoURL(_ url: URL) {
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        sourceURL = url
        originalSizeBytes = FormatHelper.fileSizeBytes(url: url)
    }

    private func startCompress() {
        guard let src = sourceURL else { return }
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil

        let chosenCodec = codec
        let chosenQuality = quality
        let task = Task {
            do {
                let out = try await VideoCompressEngine.compress(source: src, codec: chosenCodec, quality: chosenQuality) { p in
                    Task { @MainActor in progress = p }
                }
                outputURL = out
                let newSize = FormatHelper.fileSizeString(url: out)
                let grew = FormatHelper.fileSizeBytes(url: out) >= originalSizeBytes
                resultMessage = grew
                    ? L("完成，但體積沒有變小（%@）：原片可能已是高壓縮，建議改用「極限瘦身」", "\(newSize)")
                    : L("壓縮完成！實際體積：%@", "\(newSize)")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 4: Crop, Rotate & Mirror Workspace

struct VideoTransformWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedItem: PhotosPickerItem?
    @State private var didLoadInitial = false
    @State private var sourceURL: URL?
    @AppStorage(ToolSettings.cropAspect) private var aspectRaw: String = VideoAspectRatio.original.rawValue
    @State private var rotationDegrees: Int = 0
    @State private var mirrorHorizontal: Bool = false

    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var aspect: VideoAspectRatio {
        ToolSettings.clampEnum(aspectRaw, fallback: .original)
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: sourceURL != nil,
                        emptyText: L("選擇要裁切或旋轉的影片"),
                        loadedText: L("已載入影片！點擊可更換"),
                        detailText: L("目前設定：%@ ・ 旋轉 %@°%@", "\(L(aspect.rawValue))", "\(rotationDegrees)", "\(mirrorHorizontal ? L(" ・ 鏡像") : "")"),
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isExporting)   // keep colours while busy

                PickFromFilesButton(
                    contentTypes: [.movie, .video],
                    allowsMultiple: false,
                    accent: tool.accentColor,
                    isDisabled: isExporting
                ) { urls in
                    guard let first = urls.first else { return }
                    sourceURL = first
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                } onError: { msg in
                    errorMessage = msg
                }

                if let out = outputURL, isVideoFile(out) {
                    LivePreviewCard(url: out, isResult: true)
                } else if outputURL == nil, let sourceURL {
                    LivePreviewCard(
                        url: sourceURL,
                        label: L("裁切 / 旋轉效果預覽（黃框內為輸出範圍）"),
                        aspectCrop: aspect.ratio,
                        rotationDegrees: rotationDegrees,
                        mirror: mirrorHorizontal
                    )
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                Text(L("畫面裁切比例")).font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(VideoAspectRatio.allCases) { item in
                        Button(L(item.rawValue)) { aspectRaw = item.rawValue }
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(aspect == item ? Color.cyan.opacity(0.32) : Color.glassChipFill(for: colorScheme))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .buttonStyle(.plain)
                    }
                }

                Divider()
                HStack {
                    Text(L("順時針旋轉角度")).font(.headline)
                    Spacer()
                    Button {
                        rotationDegrees = (rotationDegrees + 90) % 360
                    } label: {
                        Label(L("%@° (點我 +90°)", "\(rotationDegrees)"), systemImage: "rotate.right")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.cyan.opacity(0.25))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                Toggle(L("水平鏡像翻轉 (自拍修正)"), isOn: $mirrorHorizontal)
                    .font(.subheadline.bold())
                    .tint(.cyan)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? L("渲染中 %@%", "\(Int(progress * 100))") : L("開始輸出畫面"),
                icon: "crop.rotate",
                colors: [.cyan, .blue],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startTransform()
            }

        }
        .onAppear {
            aspectRaw = ToolSettings.clampEnum(aspectRaw, fallback: VideoAspectRatio.original).rawValue
        }
        .task {
            guard !didLoadInitial, let first = initialURLs.first else { return }
            didLoadInitial = true
            sourceURL = first
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    sourceURL = movie.url
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                }
            }
        }
    }

    private func startTransform() {
        guard let src = sourceURL else { return }
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil

        let chosenAspect = aspect
        let rot = rotationDegrees
        let mirror = mirrorHorizontal
        let task = Task {
            do {
                let out = try await VideoTransformEngine.export(
                    source: src,
                    aspect: chosenAspect,
                    rotationDegrees: rot,
                    mirrorHorizontal: mirror
                ) { p in
                    Task { @MainActor in progress = p }
                }
                outputURL = out
                resultMessage = L("完成！請預覽後選擇儲存")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 5: Extract Audio & GIF Workspace

struct AudioGifExtractWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedItem: PhotosPickerItem?
    @State private var didLoadInitial = false
    @State private var sourceURL: URL?
    @AppStorage(ToolSettings.audioGifMode) private var modeRaw: String = ExtractOutputMode.m4a.rawValue
    @AppStorage(ToolSettings.audioGifFPS) private var gifFPS: Int = 12
    @AppStorage(ToolSettings.audioGifWidth) private var gifWidth: Double = 480

    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var mode: ExtractOutputMode {
        ToolSettings.clampEnum(modeRaw, fallback: .m4a)
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: sourceURL != nil,
                        emptyText: L("選擇要提取音訊或轉 GIF 的影片"),
                        loadedText: L("已載入影片！點擊可更換"),
                        detailText: nil,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isExporting)   // keep colours while busy

                PickFromFilesButton(
                    contentTypes: [.movie, .video],
                    allowsMultiple: false,
                    accent: tool.accentColor,
                    isDisabled: isExporting
                ) { urls in
                    guard let first = urls.first else { return }
                    sourceURL = first
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                } onError: { msg in
                    errorMessage = msg
                }

                if let out = outputURL, isVideoFile(out) {
                    LivePreviewCard(url: out, isResult: true)
                } else if outputURL == nil, let sourceURL {
                    LivePreviewCard(url: sourceURL, label: L("原片預覽"))
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                Text(L("輸出格式")).font(.headline)
                ForEach(ExtractOutputMode.allCases) { opt in
                    Button { modeRaw = opt.rawValue } label: {
                        HStack {
                            Image(systemName: mode == opt ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(mode == opt ? .purple : .secondary)
                            Text(L(opt.rawValue)).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(mode == opt ? Color.purple.opacity(0.18) : Color.glassRowFill(for: colorScheme))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                if mode == .gif {
                    Divider()
                    HStack {
                        Text(L("GIF 幀率")).font(.subheadline.bold())
                        Spacer()
                        Picker("GIF FPS", selection: $gifFPS) {
                            Text("10 fps").tag(10)
                            Text("12 fps").tag(12)
                            Text("15 fps").tag(15)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                    }

                    HStack {
                        Text(L("GIF 寬度限制")).font(.subheadline.bold())
                        Spacer()
                        Text("\(Int(gifWidth)) px").font(.system(.subheadline, design: .monospaced)).bold()
                    }
                    Slider(value: $gifWidth, in: 240...720, step: 60).tint(.purple)
                    Text(L("提示：為避免記憶體過載，GIF 最長自動擷取前 15 秒。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? L("轉換中 %@%", "\(Int(progress * 100))") : L("立即生成"),
                icon: mode == .gif ? "sparkles" : "waveform",
                colors: [.purple, .indigo],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startExtract()
            }

        }
        .onAppear {
            modeRaw = ToolSettings.clampEnum(modeRaw, fallback: ExtractOutputMode.m4a).rawValue
            gifFPS = ToolSettings.clampOption(gifFPS, allowed: [10, 12, 15], fallback: 12)
            gifWidth = ToolSettings.clamp(gifWidth, to: 240...720, step: 60)
        }
        .task {
            guard !didLoadInitial, let first = initialURLs.first else { return }
            didLoadInitial = true
            sourceURL = first
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    sourceURL = movie.url
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                }
            }
        }
    }

    private func startExtract() {
        guard let src = sourceURL else { return }
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil

        let chosenMode = mode
        let fps = gifFPS
        let width = gifWidth
        let task = Task {
            do {
                let out: URL
                if chosenMode == .gif {
                    out = try await AudioGifExtractEngine.generateGIF(
                        source: src, fps: fps, maxWidth: width
                    ) { p in
                        Task { @MainActor in progress = p }
                    }
                    resultMessage = L("GIF 已生成（%@），請預覽後選擇儲存", "\(FormatHelper.fileSizeString(url: out))")
                } else {
                    out = try await AudioGifExtractEngine.extractAudio(
                        source: src, asWAV: chosenMode == .wav
                    ) { p in
                        Task { @MainActor in progress = p }
                    }
                    resultMessage = L("音訊提取完成（%@）", "\(FormatHelper.fileSizeString(url: out))")
                }
                outputURL = out
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 6: Batch Image Compress & Resize Workspace

struct PhotoBatchWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var didLoadInitial = false
    @State private var imageURLs: [URL] = []
    @AppStorage(ToolSettings.batchScale) private var scalePercent: Double = 0.75
    @AppStorage(ToolSettings.batchQuality) private var quality: Double = 0.80
    @AppStorage(ToolSettings.batchFormat) private var formatRaw: String = ImageOutputFormat.jpeg.rawValue

    @State private var isProcessing = false
    @State private var exportTask: Task<Void, Never>?
    @State private var progress: Double = 0
    @State private var outputURLs: [URL] = []
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var format: ImageOutputFormat {
        ToolSettings.clampEnum(formatRaw, fallback: .jpeg)
    }

    private var formatBinding: Binding<ImageOutputFormat> {
        Binding(
            get: { format },
            set: { formatRaw = $0.rawValue }
        )
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItems, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: !imageURLs.isEmpty,
                        emptyText: L("批次選擇最多 30 張照片"),
                        loadedText: L("已選取 %@ 張照片", "\(imageURLs.count)"),
                        detailText: nil,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!isProcessing)

                PickFromFilesButton(
                    contentTypes: [.image],
                    allowsMultiple: true,
                    accent: tool.accentColor,
                    isDisabled: isProcessing
                ) { urls in
                    imageURLs = Array(urls.prefix(30))
                    outputURLs = []
                    resultMessage = nil
                    errorMessage = nil
                } onError: { msg in
                    errorMessage = msg
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURLs) {
                    outputURLs = []
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("解析度縮放比例")).font(.headline)
                    Spacer()
                    Text("\(Int(scalePercent * 100))%")
                        .font(.system(.headline, design: .monospaced))
                        .foregroundStyle(.orange)
                }
                Slider(value: $scalePercent, in: 0.2...1.0, step: 0.05).tint(.yellow)

                if format != .png {
                    HStack {
                        Text(L("壓縮品質")).font(.headline)
                        Spacer()
                        Text("\(Int(quality * 100))%")
                            .font(.system(.headline, design: .monospaced))
                            .foregroundStyle(.orange)
                    }
                    Slider(value: $quality, in: 0.2...1.0, step: 0.05).tint(.yellow)
                }

                Divider()
                Text(L("輸出格式")).font(.headline)
                Picker("Format", selection: formatBinding) {
                    ForEach(ImageOutputFormat.allCases) { f in
                        Text(L(f.rawValue)).tag(f)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isProcessing)

            ActionGradientButton(
                title: isProcessing ? L("批次轉換中 %@%", "\(Int(progress * 100))") : L("開始批次處理"),
                icon: "photo.stack.fill",
                colors: [.yellow, .orange],
                isBusy: isProcessing,
                isEnabled: !imageURLs.isEmpty && !isProcessing,
                progress: progress
            ) {
                startBatch()
            }

        }
        .onAppear {
            scalePercent = ToolSettings.clamp(scalePercent, to: 0.2...1.0, step: 0.05)
            quality = ToolSettings.clamp(quality, to: 0.2...1.0, step: 0.05)
            formatRaw = ToolSettings.clampEnum(formatRaw, fallback: ImageOutputFormat.jpeg).rawValue
        }
        .task {
            guard !didLoadInitial, !initialURLs.isEmpty else { return }
            didLoadInitial = true
            imageURLs = Array(initialURLs.prefix(30))
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [URL] = []
                for item in items {
                    if let f = try? await item.loadTransferable(type: PickedImageFile.self) {
                        loaded.append(f.url)
                    }
                }
                imageURLs = loaded
                resultMessage = nil
                errorMessage = nil
            }
        }
    }

    private func startBatch() {
        isProcessing = true
        outputURLs = []
        progress = 0
        resultMessage = nil
        errorMessage = nil

        let urls = imageURLs, scale = scalePercent, q = quality, fmt = format
        let task = Task {
            do {
                let outs = try await PhotoBatchEngine.processBatch(
                    urls: urls,
                    scalePercent: scale,
                    quality: q,
                    format: fmt
                ) { p in
                    Task { @MainActor in progress = p }
                }
                outputURLs = outs
                let totalOutBytes = outs.reduce(0) { $0 + FormatHelper.fileSizeBytes(url: $1) }
                let sizeStr = ByteCountFormatter.string(fromByteCount: totalOutBytes, countStyle: .file)
                resultMessage = L("成功處理 %@ 張照片（總計 %@）", "\(outs.count)", "\(sizeStr)")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isProcessing = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 7: Privacy EXIF Strip Workspace

struct PrivacyExifWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @State private var isBusy = false
    @State private var exportTask: Task<Void, Never>?
    @State private var didLoadInitial = false

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var report: PhotoMetadataReport?
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItem, matching: .images, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: sourceURL != nil,
                        emptyText: L("選擇照片檢視隱藏 EXIF / GPS 定位"),
                        loadedText: L("已讀取照片中繼資料！點擊可更換"),
                        detailText: nil,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)

                PickFromFilesButton(
                    contentTypes: [.image],
                    allowsMultiple: false,
                    accent: tool.accentColor,
                    isDisabled: isBusy
                ) { urls in
                    guard let first = urls.first else { return }
                    sourceURL = first
                    report = PrivacyExifEngine.inspect(url: first)
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                } onError: { msg in
                    errorMessage = msg
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            if let report {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: report.gpsCoordinates != nil ? "location.fill" : "shield.checkmark.fill")
                            .foregroundStyle(report.gpsCoordinates != nil ? .red : .green)
                        Text(report.gpsCoordinates != nil ? L("警告：偵測到 GPS 精確座標！") : L("未偵測到 GPS 位置資訊"))
                            .font(.headline)
                            .foregroundStyle(report.gpsCoordinates != nil ? .red : .primary)
                    }

                    Divider()

                    if report.rawSummary.isEmpty {
                        Text(L("此照片無額外相機中繼資料。"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(report.rawSummary, id: \.0) { key, val in
                            HStack(alignment: .top) {
                                Text(key)
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 90, alignment: .leading)
                                Text(val)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(16)
                .iosGlass(cornerRadius: 22, tint: .indigo)
            }

            ActionGradientButton(
                title: L("一鍵抹除所有隱私資訊"),
                icon: "eye.slash.fill",
                colors: [.indigo, .purple],
                isBusy: isBusy,
                isEnabled: sourceURL != nil && !isBusy
            ) {
                cleanAndSave()
            }

        }
        .task {
            guard !didLoadInitial, let first = initialURLs.first else { return }
            didLoadInitial = true
            sourceURL = first
            report = PrivacyExifEngine.inspect(url: first)
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task {
                if let f = try? await item.loadTransferable(type: PickedImageFile.self) {
                    sourceURL = f.url
                    report = PrivacyExifEngine.inspect(url: f.url)
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                }
            }
        }
    }

    private func cleanAndSave() {
        guard let src = sourceURL, !isBusy else { return }
        isBusy = true
        resultMessage = nil
        errorMessage = nil
        let task = Task {
            do {
                let cleanURL = try await Task.detached { try PrivacyExifEngine.stripMetadata(url: src) }.value
                try Task.checkCancellation()
                outputURL = cleanURL
                resultMessage = L("已徹底清除 GPS 與相機資訊！")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 8: Stitch & Watermark Workspace

struct PhotoStitchWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @State private var isBusy = false
    @State private var exportTask: Task<Void, Never>?
    @State private var didLoadInitial = false

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var imageURLs: [URL] = []
    @AppStorage(ToolSettings.stitchDirection) private var directionRaw: String = StitchDirection.vertical.rawValue
    @AppStorage(ToolSettings.stitchSpacing) private var spacing: Double = 0
    @AppStorage(ToolSettings.stitchWatermarkText) private var watermarkText: String = "@PIXEL_BOX"
    @AppStorage(ToolSettings.stitchWatermarkOpacity) private var watermarkOpacity: Double = 0.75

    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var direction: StitchDirection {
        ToolSettings.clampEnum(directionRaw, fallback: .vertical)
    }

    private var directionBinding: Binding<StitchDirection> {
        Binding(
            get: { direction },
            set: { directionRaw = $0.rawValue }
        )
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItems, maxSelectionCount: 15, matching: .images, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: !imageURLs.isEmpty,
                        emptyText: L("選擇 1~15 張截圖進行拼接或加浮水印"),
                        loadedText: L("已選取 %@ 張圖片", "\(imageURLs.count)"),
                        detailText: nil,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)

                PickFromFilesButton(
                    contentTypes: [.image],
                    allowsMultiple: true,
                    accent: tool.accentColor,
                    isDisabled: isBusy
                ) { urls in
                    imageURLs = Array(urls.prefix(15))
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                } onError: { msg in
                    errorMessage = msg
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                Text(L("拼接方向")).font(.headline)
                Picker("Direction", selection: directionBinding) {
                    ForEach(StitchDirection.allCases) { d in
                        Text(L(d.rawValue)).tag(d)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text(L("圖片間距")).font(.subheadline.bold())
                    Spacer()
                    Text("\(Int(spacing)) px").font(.system(.subheadline, design: .monospaced))
                }
                Slider(value: $spacing, in: 0...40, step: 2).tint(.mint)

                Divider()
                Text(L("右下角浮水印印章 (留空則不加)")).font(.headline)
                TextField(L("輸入浮水印文字…"), text: $watermarkText)
                    .textFieldStyle(.roundedBorder)
                    .doneSubmit()

                HStack {
                    Text(L("浮水印透明度")).font(.subheadline.bold())
                    Spacer()
                    Text("\(Int(watermarkOpacity * 100))%").font(.system(.subheadline, design: .monospaced))
                }
                Slider(value: $watermarkOpacity, in: 0.2...1.0, step: 0.05).tint(.mint)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)

            ActionGradientButton(
                title: L("開始合成長圖"),
                icon: "rectangle.split.1x2.fill",
                colors: [.mint, .teal],
                isBusy: isBusy,
                isEnabled: !imageURLs.isEmpty && !isBusy
            ) {
                generateStitch()
            }

        }
        .onAppear {
            directionRaw = ToolSettings.clampEnum(directionRaw, fallback: StitchDirection.vertical).rawValue
            spacing = ToolSettings.clamp(spacing, to: 0...40, step: 2)
            watermarkOpacity = ToolSettings.clamp(watermarkOpacity, to: 0.2...1.0, step: 0.05)
        }
        .task {
            guard !didLoadInitial, !initialURLs.isEmpty else { return }
            didLoadInitial = true
            imageURLs = Array(initialURLs.prefix(15))
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [URL] = []
                for item in items {
                    if let f = try? await item.loadTransferable(type: PickedImageFile.self) {
                        loaded.append(f.url)
                    }
                }
                imageURLs = loaded
                resultMessage = nil
                errorMessage = nil
                outputURL = nil
            }
        }
    }

    private func generateStitch() {
        guard !isBusy else { return }
        isBusy = true
        resultMessage = nil
        errorMessage = nil
        let urls = imageURLs, dir = direction, gap = CGFloat(spacing)
        let text = watermarkText, opacity = watermarkOpacity
        let task = Task {
            do {
                let out = try await Task.detached {
                    try PhotoStitchWatermarkEngine.stitchAndWatermark(
                        urls: urls, direction: dir, spacing: gap,
                        watermarkText: text, watermarkOpacity: opacity
                    )
                }.value
                try Task.checkCancellation()
                outputURL = out
                resultMessage = L("合成完成（%@）", "\(FormatHelper.fileSizeString(url: out))")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Tool 9: Images to PDF Workspace

struct ImagesToPDFWorkspaceView: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    @EnvironmentObject private var session: WorkspaceSession
    @State private var isBusy = false
    @State private var exportTask: Task<Void, Never>?
    @State private var didLoadInitial = false

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var imageURLs: [URL] = []
    @AppStorage(ToolSettings.pdfLayout) private var presetRaw: String = PDFPagePreset.a4Fit.rawValue
    @AppStorage(ToolSettings.pdfScanEnhance) private var scanEnhance: Bool = true

    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var preset: PDFPagePreset {
        ToolSettings.clampEnum(presetRaw, fallback: .a4Fit)
    }

    private var presetBinding: Binding<PDFPagePreset> {
        Binding(
            get: { preset },
            set: { presetRaw = $0.rawValue }
        )
    }

    var body: some View {
        ToolSplitLayout(spacing: 16) {
            VStack(spacing: 16) {
                PhotosPicker(selection: $selectedItems, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                    PickerCardLabel(
                        isLoaded: !imageURLs.isEmpty,
                        emptyText: L("選擇要合併成 PDF 的文件或照片"),
                        loadedText: L("已選取 %@ 頁圖片", "\(imageURLs.count)"),
                        detailText: nil,
                        accent: tool.accentColor
                    )
                }
                .buttonStyle(.plain)

                PickFromFilesButton(
                    contentTypes: [.image],
                    allowsMultiple: true,
                    accent: tool.accentColor,
                    isDisabled: isBusy
                ) { urls in
                    imageURLs = Array(urls.prefix(30))
                    resultMessage = nil
                    errorMessage = nil
                    outputURL = nil
                } onError: { msg in
                    errorMessage = msg
                }

                StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, outputs: outputURL.map { [$0] } ?? []) {
                    outputURL = nil
                    resultMessage = nil
                }
            }
            .toolMediaPane()

            VStack(alignment: .leading, spacing: 14) {
                Text(L("PDF 頁面版型")).font(.headline)
                Picker("Preset", selection: presetBinding) {
                    ForEach(PDFPagePreset.allCases) { p in
                        Text(L(p.rawValue)).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(L("文件掃描增強 (提高對比度使文字更清晰)"), isOn: $scanEnhance)
                    .font(.subheadline.bold())
                    .tint(.red)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)

            ActionGradientButton(
                title: L("生成 PDF 文件"),
                icon: "doc.richtext.fill",
                colors: [.red, .orange],
                isBusy: isBusy,
                isEnabled: !imageURLs.isEmpty && !isBusy
            ) {
                buildPDF()
            }

        }
        .onAppear {
            presetRaw = ToolSettings.clampEnum(presetRaw, fallback: PDFPagePreset.a4Fit).rawValue
        }
        .task {
            guard !didLoadInitial, !initialURLs.isEmpty else { return }
            didLoadInitial = true
            imageURLs = Array(initialURLs.prefix(30))
        }
        .onDisappear { exportTask?.cancel() }
        .onChange(of: selectedItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var loaded: [URL] = []
                for item in items {
                    if let f = try? await item.loadTransferable(type: PickedImageFile.self) {
                        loaded.append(f.url)
                    }
                }
                imageURLs = loaded
                resultMessage = nil
                errorMessage = nil
                outputURL = nil
            }
        }
    }

    private func buildPDF() {
        guard !isBusy else { return }
        isBusy = true
        resultMessage = nil
        errorMessage = nil
        let urls = imageURLs, page = preset, enhance = scanEnhance
        let task = Task {
            do {
                let pdf = try await Task.detached {
                    try ImagesToPDFEngine.createPDF(urls: urls, preset: page, scanEnhance: enhance)
                }.value
                try Task.checkCancellation()
                outputURL = pdf
                resultMessage = L("PDF 生成完成（共 %@ 頁，%@）", "\(urls.count)", "\(FormatHelper.fileSizeString(url: pdf))")
            } catch is CancellationError {
                // User cancelled export.
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
            exportTask = nil
            session.endExport()
        }
        exportTask = task
        session.beginExport { task.cancel() }
    }
}

// MARK: - Reusable Workspace UI Components

struct PickFromFilesButton: View {
    let contentTypes: [UTType]
    let allowsMultiple: Bool
    let accent: Color
    var isDisabled: Bool = false
    let onPicked: ([URL]) -> Void
    let onError: (String) -> Void

    @State private var showImporter = false

    var body: some View {
        Button {
            showImporter = true
        } label: {
            Label(L("從檔案選擇"), systemImage: "folder")
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .iosGlass(cornerRadius: 14, tint: accent)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isDisabled)
        .opacity(isDisabled ? 0.6 : 1)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: contentTypes,
            allowsMultipleSelection: allowsMultiple
        ) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                do {
                    let copied = try FileImportHelper.copyPickedFiles(urls, prefix: "file")
                    onPicked(copied)
                } catch {
                    onError(L("讀取失敗：%@", "\(error.localizedDescription)"))
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    onError(L("讀取失敗：%@", "\(error.localizedDescription)"))
                }
            }
        }
    }
}

struct PickerCardLabel: View {
    let isLoaded: Bool
    let emptyText: String
    let loadedText: String
    let detailText: String?
    let accent: Color
    var isLoading: Bool = false

    var body: some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.large)
            } else {
                Image(systemName: isLoaded ? "checkmark.seal.fill" : "plus.square.dashed")
                    .font(.system(size: 36))
                    .foregroundStyle(isLoaded ? .green : accent)
            }
            Text(isLoading ? L("讀取影片中…（大檔或 iCloud 影片需要一點時間）") : (isLoaded ? loadedText : emptyText))
                .font(.subheadline.bold())
                .multilineTextAlignment(.center)
            if let detailText {
                Text(detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 12)
        .iosGlass(cornerRadius: 22, tint: accent)
    }
}

struct ActionGradientButton: View {
    let title: String
    let icon: String
    let colors: [Color]
    let isBusy: Bool
    let isEnabled: Bool
    var progress: Double? = nil
    let action: () -> Void

    var body: some View {
        mainButton
            .preference(key: BusyStateKey.self, value: isBusy ? BusyState(progress: progress, colors: colors) : nil)
    }

    private var mainButton: some View {
        Button {
            HapticFeedback.impact(.medium)
            action()
        } label: {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    if isBusy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: icon)
                    }
                    Text(title)
                        .font(.headline)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: (colors.first ?? .orange).opacity(0.35), radius: 10, y: 5)
            .opacity((isEnabled || isBusy) ? 1 : 0.5)   // stay bright while working
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onChange(of: isBusy) { _, busy in
            // Screen lock suspends AVFoundation exports, so keep the device awake while busy.
            UIApplication.shared.isIdleTimerDisabled = busy
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

struct StatusBannerView: View {
    let resultMessage: String?
    let errorMessage: String?
    var outputs: [URL] = []
    var onDiscard: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            if !outputs.isEmpty {
                ResultReviewCard(message: resultMessage, outputs: outputs, onDiscard: onDiscard)
            } else if let resultMessage {
                Label(resultMessage, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.bold())
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - Time-lapse predicted output duration with social-media targets

struct PredictedDurationPanel: View {
    let sourceDuration: Double?
    @Binding var speed: Double
    @Binding var lockedTarget: Int
    @Environment(\.colorScheme) private var colorScheme

    private let targets: [(seconds: Double, label: String)] = [
        (15, "15s"), (30, "30s"), (60, "60s"), (90, "90s")
    ]

    private var predicted: Double? {
        guard let d = sourceDuration, d > 0 else { return nil }
        return d / max(SpeedFormat.minSpeed, speed)
    }

    static func format(_ seconds: Double) -> String {
        if seconds < 60 { return String(format: "%.1fs", seconds) }
        let total = Int(seconds.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// Clean speed that fits the output within the target duration (supports slow-mo and speed-up).
    private func speedFor(_ target: Double) -> Double? {
        guard let d = sourceDuration, d > 0 else { return nil }
        return SpeedFormat.speedForTarget(sourceDuration: d, targetSeconds: target)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "timer").foregroundStyle(.orange)
                Text(L("預計輸出長度")).font(.subheadline.bold())
                Spacer()
                Text(predicted.map(Self.format) ?? "--")
                    .font(.system(size: 28, weight: .black, design: .monospaced))
                    .foregroundStyle(.orange)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: speed)
            }

            if lockedTarget > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(L("目標 %@s（已記住）", "\(lockedTarget)"))
                        .font(.caption.bold())
                    Button {
                        withAnimation(.snappy) { lockedTarget = 0 }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("清除記住的目標長度"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.18))
                .clipShape(Capsule())
            }

            if let d = sourceDuration {
                Text(L("原片 %@ ÷ %@x", "\(Self.format(d))", "\(SpeedFormat.valueString(speed))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TargetTimeline(predicted: predicted ?? d, targets: targets.map { $0.seconds })
                    .frame(height: 28)

                Text(L("一鍵對準平台長度（Reels / TikTok / Shorts）"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(targets.indices, id: \.self) { i in
                        let t = targets[i]
                        let fits = (predicted ?? .infinity) <= t.seconds
                        let isLocked = lockedTarget == Int(t.seconds)
                        let s = speedFor(t.seconds)
                        Button {
                            if let s {
                                HapticFeedback.selection()
                                withAnimation(.snappy) {
                                    speed = s
                                    lockedTarget = Int(t.seconds)
                                }
                            }
                        } label: {
                            VStack(spacing: 2) {
                                HStack(spacing: 3) {
                                    if isLocked {
                                        Image(systemName: "pin.fill").font(.system(size: 8, weight: .bold))
                                    } else if fits {
                                        Image(systemName: "checkmark").font(.system(size: 9, weight: .black))
                                    }
                                    Text(t.label).font(.system(.caption, design: .monospaced)).bold()
                                }
                                Text(s.map { SpeedFormat.label($0) } ?? L("太長"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(isLocked ? Color.orange.opacity(0.32) : (fits ? Color.green.opacity(0.25) : Color.glassChipFill(for: colorScheme)))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(s == nil)
                    }
                }
            } else {
                Text(L("選擇影片後會即時計算輸出長度")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// 0–120s scale with tick marks at each target and a marker for the predicted length.
struct TargetTimeline: View {
    let predicted: Double
    let targets: [Double]
    private let scaleMax: Double = 120
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (sec: Double) -> CGFloat in CGFloat(min(sec, scaleMax) / scaleMax) * w }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.glassTrackFill(for: colorScheme)).frame(height: 6)
                Capsule()
                    .fill(LinearGradient(colors: [.green, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, x(predicted)), height: 6)
                    .animation(.snappy, value: predicted)
                ForEach(targets, id: \.self) { t in
                    VStack(spacing: 1) {
                        Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 1.5, height: 12)
                        Text("\(Int(t))").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .position(x: x(t), y: 14)
                }
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .position(x: x(predicted), y: 2)
                    .animation(.snappy, value: predicted)
            }
        }
    }
}
