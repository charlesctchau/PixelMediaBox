import AVFoundation
import PhotosUI
import UIKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tool 1: Timelapse & Speed Workspace

struct SpeedWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var isLoadingPick = false
    @State private var elapsedSeconds = 0
    @State private var sourceDuration: Double?
    @State private var bgmURL: URL?
    @State private var showBGMImporter = false

    @State private var speedMultiplier: Double = 8.0
    @State private var targetFPS: Int = 30
    @State private var audioMode: AudioMode = .pitchCorrected

    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var canExport: Bool {
        guard sourceURL != nil, !isExporting else { return false }
        if audioMode == .customBGM { return bgmURL != nil }
        return true
    }

    private var outputDurationText: String? {
        guard let d = sourceDuration else { return nil }
        return String(format: "原片 %.1f 秒 → 輸出約 %.1f 秒", d, d / speedMultiplier)
    }

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: sourceURL != nil,
                    emptyText: "點擊從相簿選擇影片（免上傳直讀）",
                    loadedText: "已載入影片！可重新點擊更換",
                    detailText: errorMessage != nil && sourceURL == nil ? errorMessage : outputDurationText,
                    accent: tool.accentColor,
                    isLoading: isLoadingPick
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            if let out = outputURL, isVideoFile(out) {
                LivePreviewCard(url: out, isResult: true)
            } else if let sourceURL {
                LivePreviewCard(url: sourceURL, rate: speedMultiplier, label: "加速效果預覽")
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("縮時速度倍率").font(.headline)
                    Spacer()
                    Text("\(Int(speedMultiplier))x")
                        .font(.system(.title3, design: .monospaced)).bold()
                        .foregroundStyle(.orange)
                }

                Slider(value: $speedMultiplier, in: 1...64, step: 1).tint(.orange)

                HStack(spacing: 8) {
                    ForEach([2, 4, 8, 16, 32, 64], id: \.self) { preset in
                        Button("\(preset)x") { speedMultiplier = Double(preset) }
                            .font(.system(.caption, design: .monospaced)).bold()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Int(speedMultiplier) == preset ? Color.orange.opacity(0.35) : Color.white.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                Divider()
                Text("音軌處理模式").font(.headline)

                ForEach(AudioMode.allCases) { mode in
                    Button { audioMode = mode } label: {
                        HStack {
                            Image(systemName: audioMode == mode ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(audioMode == mode ? .orange : .secondary)
                            Text(mode.rawValue).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(audioMode == mode ? Color.orange.opacity(0.18) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                if (audioMode == .pitchCorrected || audioMode == .keepFast) && speedMultiplier > SpeedEngine.maxPitchCorrectedSpeed {
                    Text("原聲最高支援 32x，超過時輸出會自動靜音。")
                        .font(.caption).foregroundStyle(.orange)
                }

                if audioMode == .customBGM {
                    Button { showBGMImporter = true } label: {
                        Label(bgmURL?.lastPathComponent ?? "選擇音樂檔案…", systemImage: "music.note")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(10)
                            .background(Color.purple.opacity(0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                HStack {
                    Text("輸出幀率 (FPS)").font(.headline)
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
                title: isExporting ? (progress < 0.01 ? "準備中… 已過 \(elapsedSeconds) 秒" : "處理中 \(Int(progress * 100))% ・ 已過 \(elapsedSeconds) 秒") : "啟動本機硬體加速輸出",
                icon: "cpu.fill",
                colors: [.orange, .pink],
                isBusy: isExporting,
                isEnabled: canExport,
                progress: progress
            ) {
                startExport()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .fileImporter(isPresented: $showBGMImporter, allowedContentTypes: [.audio]) { result in
            importBGM(result)
        }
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
                errorMessage = "無法讀取這支影片"
                return
            }
            if let old = sourceURL { try? FileManager.default.removeItem(at: old) }
            sourceURL = movie.url
            let d = try await AVURLAsset(url: movie.url).load(.duration)
            sourceDuration = d.seconds
        } catch {
            errorMessage = "讀取失敗：\(error.localizedDescription)"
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
            errorMessage = "無法讀取音樂檔：\(error.localizedDescription)"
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
        let speed = speedMultiplier, fps = targetFPS, mode = audioMode, bgm = bgmURL

        Task {
            do {
                let out = try await SpeedEngine.export(
                    source: src, bgm: bgm, speed: speed, fps: fps, audioMode: mode
                ) { p in
                    Task { @MainActor in progress = p }
                }
                try await PhotoLibrarySaver.saveVideo(out)
                outputURL = out
                resultMessage = "完成！已存入相簿（\(FormatHelper.fileSizeString(url: out))）"
            } catch {
                errorMessage = error.localizedDescription
            }
            ticker.cancel()
            isExporting = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

// MARK: - Tool 2: Lossless Trim & Merge Workspace

struct TrimMergeWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var clips: [VideoClipSegment] = []
    @State private var fillFrame = false
    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var totalOutputSeconds: Double {
        clips.reduce(0) { $0 + max(0.1, $1.trimEnd - $1.trimStart) }
    }

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItems, maxSelectionCount: 10, matching: .videos, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: !clips.isEmpty,
                    emptyText: "選擇 1~10 支影片進行裁切或合併",
                    loadedText: "已加入 \(clips.count) 段影片（點擊可新增更多）",
                    detailText: clips.isEmpty ? nil : String(format: "預估合併總長：%.1f 秒", totalOutputSeconds),
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            if let out = outputURL, isVideoFile(out) {
                LivePreviewCard(url: out, isResult: true)
            }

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

                            Text(String(format: "片段區間：%.1fs ~ %.1fs (總長 %.1fs)", clip.trimStart, clip.trimEnd, clip.duration))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack {
                                Text("起點").font(.caption2)
                                Slider(
                                    value: $clip.trimStart,
                                    in: 0...max(0.1, clip.trimEnd - 0.2)
                                )
                                .tint(.pink)
                            }
                            HStack {
                                Text("終點").font(.caption2)
                                Slider(
                                    value: $clip.trimEnd,
                                    in: min(clip.duration, clip.trimStart + 0.2)...max(0.2, clip.duration)
                                )
                                .tint(.pink)
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(14)
                .iosGlass(cornerRadius: 22)
            }

            if clips.count > 1 {
                Toggle(isOn: $fillFrame) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("方向不同時填滿畫面").font(.subheadline.bold())
                        Text(fillFrame ? "放大並裁掉多出部分（無黑邊）" : "完整保留畫面（直/橫混合會有黑邊）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tint(.pink)
                .padding(14)
                .iosGlass(cornerRadius: 18)
            }

            ActionGradientButton(
                title: isExporting ? "剪輯合成中 \(Int(progress * 100))%" : (clips.count > 1 ? "合併並存入相簿（會重新編碼）" : "光速裁切並存入相簿"),
                icon: "scissors",
                colors: [.pink, .orange],
                isBusy: isExporting,
                isEnabled: !clips.isEmpty && !isExporting,
                progress: progress
            ) {
                startExport()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
        .onChange(of: selectedItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await appendClips(items) }
        }
    }

    private func appendClips(_ items: [PhotosPickerItem]) async {
        errorMessage = nil
        resultMessage = nil
        for item in items {
            if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                let d = (try? await AVURLAsset(url: movie.url).load(.duration).seconds) ?? 1.0
                let seg = VideoClipSegment(
                    url: movie.url,
                    name: "片段 #\(clips.count + 1)",
                    duration: max(0.2, d),
                    trimStart: 0,
                    trimEnd: max(0.2, d)
                )
                clips.append(seg)
            }
        }
        selectedItems = []
    }

    private func startExport() {
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil
        let snapshot = clips
        let fill = fillFrame

        Task {
            do {
                let out = try await TrimMergeEngine.export(clips: snapshot, fill: fill) { p in
                    Task { @MainActor in progress = p }
                }
                try await PhotoLibrarySaver.saveVideo(out)
                outputURL = out
                resultMessage = "完成！已存入相簿（\(FormatHelper.fileSizeString(url: out))）"
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Tool 3: Video Compression Workspace

struct VideoCompressWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var originalSizeBytes: Int64 = 0
    @State private var codec: VideoCodecOption = .hevc
    @State private var quality: VideoQualityPreset = .balanced

    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private var estimateText: String? {
        guard originalSizeBytes > 0 else { return nil }
        let origStr = ByteCountFormatter.string(fromByteCount: originalSizeBytes, countStyle: .file)
        let estBytes = Int64(Double(originalSizeBytes) * quality.estimatedFactor * (codec == .hevc ? 0.8 : 1.0))
        let estStr = ByteCountFormatter.string(fromByteCount: estBytes, countStyle: .file)
        return "原始大小：\(origStr) → 預估壓縮後約 \(estStr)"
    }

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: sourceURL != nil,
                    emptyText: "從相簿選擇需要瘦身的影片",
                    loadedText: "已載入影片！點擊可更換",
                    detailText: estimateText,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            if let out = outputURL, isVideoFile(out) {
                LivePreviewCard(url: out, isResult: true)
            } else if let sourceURL {
                LivePreviewCard(url: sourceURL, label: "原片預覽")
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("視訊編碼格式").font(.headline)
                ForEach(VideoCodecOption.allCases) { opt in
                    Button { codec = opt } label: {
                        HStack {
                            Image(systemName: codec == opt ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(codec == opt ? .green : .secondary)
                            Text(opt.rawValue).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(codec == opt ? Color.green.opacity(0.18) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                Text("壓縮目標畫質").font(.headline)
                ForEach(VideoQualityPreset.allCases) { preset in
                    Button { quality = preset } label: {
                        HStack {
                            Image(systemName: quality == preset ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(quality == preset ? .green : .secondary)
                            Text(preset.rawValue).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(quality == preset ? Color.green.opacity(0.18) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? "硬體壓縮中 \(Int(progress * 100))%" : "開始壓縮並存入相簿",
                icon: "arrow.down.right.and.arrow.up.left",
                colors: [.green, .mint],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startCompress()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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
            sourceURL = movie.url
            originalSizeBytes = FormatHelper.fileSizeBytes(url: movie.url)
        }
    }

    private func startCompress() {
        guard let src = sourceURL else { return }
        isExporting = true
        progress = 0
        resultMessage = nil
        errorMessage = nil
        outputURL = nil

        Task {
            do {
                let out = try await VideoCompressEngine.compress(source: src, codec: codec, quality: quality) { p in
                    Task { @MainActor in progress = p }
                }
                try await PhotoLibrarySaver.saveVideo(out)
                outputURL = out
                let newSize = FormatHelper.fileSizeString(url: out)
                let grew = FormatHelper.fileSizeBytes(url: out) >= originalSizeBytes
                resultMessage = grew
                    ? "完成，但體積沒有變小（\(newSize)）：原片可能已是高壓縮，建議改用「極限瘦身」。已存入相簿"
                    : "壓縮完成！實際體積：\(newSize)，已存入相簿"
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Tool 4: Crop, Rotate & Mirror Workspace

struct VideoTransformWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var aspect: VideoAspectRatio = .original
    @State private var rotationDegrees: Int = 0
    @State private var mirrorHorizontal: Bool = false

    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: sourceURL != nil,
                    emptyText: "選擇要裁切或旋轉的影片",
                    loadedText: "已載入影片！點擊可更換",
                    detailText: "目前設定：\(aspect.rawValue) ・ 旋轉 \(rotationDegrees)°\(mirrorHorizontal ? " ・ 鏡像" : "")",
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            if let out = outputURL, isVideoFile(out) {
                LivePreviewCard(url: out, isResult: true)
            } else if let sourceURL {
                LivePreviewCard(
                    url: sourceURL,
                    label: "裁切 / 旋轉效果預覽（黃框內為輸出範圍）",
                    aspectCrop: aspect.ratio,
                    rotationDegrees: rotationDegrees,
                    mirror: mirrorHorizontal
                )
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("畫面裁切比例").font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(VideoAspectRatio.allCases) { item in
                        Button(item.rawValue) { aspect = item }
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(aspect == item ? Color.cyan.opacity(0.32) : Color.white.opacity(0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .buttonStyle(.plain)
                    }
                }

                Divider()
                HStack {
                    Text("順時針旋轉角度").font(.headline)
                    Spacer()
                    Button {
                        rotationDegrees = (rotationDegrees + 90) % 360
                    } label: {
                        Label("\(rotationDegrees)° (點我 +90°)", systemImage: "rotate.right")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.cyan.opacity(0.25))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                Toggle("水平鏡像翻轉 (自拍修正)", isOn: $mirrorHorizontal)
                    .font(.subheadline.bold())
                    .tint(.cyan)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? "渲染中 \(Int(progress * 100))%" : "輸出畫面並存入相簿",
                icon: "crop.rotate",
                colors: [.cyan, .blue],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startTransform()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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

        Task {
            do {
                let out = try await VideoTransformEngine.export(
                    source: src,
                    aspect: aspect,
                    rotationDegrees: rotationDegrees,
                    mirrorHorizontal: mirrorHorizontal
                ) { p in
                    Task { @MainActor in progress = p }
                }
                try await PhotoLibrarySaver.saveVideo(out)
                outputURL = out
                resultMessage = "完成！已存入相簿"
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Tool 5: Extract Audio & GIF Workspace

struct AudioGifExtractWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var mode: ExtractOutputMode = .m4a
    @State private var gifFPS: Int = 12
    @State private var gifWidth: Double = 480

    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItem, matching: .videos, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: sourceURL != nil,
                    emptyText: "選擇要提取音訊或轉 GIF 的影片",
                    loadedText: "已載入影片！點擊可更換",
                    detailText: nil,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            if let out = outputURL, isVideoFile(out) {
                LivePreviewCard(url: out, isResult: true)
            } else if let sourceURL {
                LivePreviewCard(url: sourceURL, label: "原片預覽")
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("輸出格式").font(.headline)
                ForEach(ExtractOutputMode.allCases) { opt in
                    Button { mode = opt } label: {
                        HStack {
                            Image(systemName: mode == opt ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(mode == opt ? .purple : .secondary)
                            Text(opt.rawValue).font(.subheadline)
                            Spacer()
                        }
                        .padding(10)
                        .background(mode == opt ? Color.purple.opacity(0.18) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                if mode == .gif {
                    Divider()
                    HStack {
                        Text("GIF 幀率").font(.subheadline.bold())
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
                        Text("GIF 寬度限制").font(.subheadline.bold())
                        Spacer()
                        Text("\(Int(gifWidth)) px").font(.system(.subheadline, design: .monospaced)).bold()
                    }
                    Slider(value: $gifWidth, in: 240...720, step: 60).tint(.purple)
                    Text("提示：為避免記憶體過載，GIF 最長自動擷取前 15 秒。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isExporting)   // keep colours while busy

            ActionGradientButton(
                title: isExporting ? "轉換中 \(Int(progress * 100))%" : "立即生成並分享/儲存",
                icon: mode == .gif ? "sparkles" : "waveform",
                colors: [.purple, .indigo],
                isBusy: isExporting,
                isEnabled: sourceURL != nil && !isExporting,
                progress: progress
            ) {
                startExtract()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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

        Task {
            do {
                let out: URL
                if mode == .gif {
                    out = try await AudioGifExtractEngine.generateGIF(
                        source: src, fps: gifFPS, maxWidth: gifWidth
                    ) { p in
                        Task { @MainActor in progress = p }
                    }
                    var savedToPhotos = true
                    do { try await PhotoLibrarySaver.saveImageFile(out) } catch { savedToPhotos = false }
                    let sizeText = FormatHelper.fileSizeString(url: out)
                    resultMessage = savedToPhotos
                        ? "GIF 已生成並存入相簿（\(sizeText)）"
                        : "GIF 已生成（\(sizeText)），但無法存入相簿，請用下方分享按鈕儲存"
                } else {
                    out = try await AudioGifExtractEngine.extractAudio(
                        source: src, asWAV: mode == .wav
                    ) { p in
                        Task { @MainActor in progress = p }
                    }
                    resultMessage = "音訊提取完成（\(FormatHelper.fileSizeString(url: out))），請點下方分享存檔！"
                }
                outputURL = out
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Tool 6: Batch Image Compress & Resize Workspace

struct PhotoBatchWorkspaceView: View {
    let tool: PixelToolItem

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var imageURLs: [URL] = []
    @State private var scalePercent: Double = 0.75
    @State private var quality: Double = 0.80
    @State private var format: ImageOutputFormat = .jpeg

    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItems, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: !imageURLs.isEmpty,
                    emptyText: "批次選擇最多 30 張照片",
                    loadedText: "已選取 \(imageURLs.count) 張照片",
                    detailText: nil,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isProcessing)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("解析度縮放比例").font(.headline)
                    Spacer()
                    Text("\(Int(scalePercent * 100))%")
                        .font(.system(.headline, design: .monospaced))
                        .foregroundStyle(.orange)
                }
                Slider(value: $scalePercent, in: 0.2...1.0, step: 0.05).tint(.yellow)

                if format != .png {
                    HStack {
                        Text("壓縮品質").font(.headline)
                        Spacer()
                        Text("\(Int(quality * 100))%")
                            .font(.system(.headline, design: .monospaced))
                            .foregroundStyle(.orange)
                    }
                    Slider(value: $quality, in: 0.2...1.0, step: 0.05).tint(.yellow)
                }

                Divider()
                Text("輸出格式").font(.headline)
                Picker("Format", selection: $format) {
                    ForEach(ImageOutputFormat.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)
            .allowsHitTesting(!isProcessing)

            ActionGradientButton(
                title: isProcessing ? "批次轉換中 \(Int(progress * 100))%" : "批次處理並存入相簿",
                icon: "photo.stack.fill",
                colors: [.yellow, .orange],
                isBusy: isProcessing,
                isEnabled: !imageURLs.isEmpty && !isProcessing,
                progress: progress
            ) {
                startBatch()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: nil)
        }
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
        progress = 0
        resultMessage = nil
        errorMessage = nil

        Task {
            do {
                let outs = try await PhotoBatchEngine.processBatch(
                    urls: imageURLs,
                    scalePercent: scalePercent,
                    quality: quality,
                    format: format
                ) { p in
                    Task { @MainActor in progress = p }
                }
                try await PhotoLibrarySaver.saveImageFiles(outs)
                let totalOutBytes = outs.reduce(0) { $0 + FormatHelper.fileSizeBytes(url: $1) }
                let sizeStr = ByteCountFormatter.string(fromByteCount: totalOutBytes, countStyle: .file)
                resultMessage = "成功處理 \(outs.count) 張照片（總計 \(sizeStr)）並存入相簿！"
            } catch {
                errorMessage = error.localizedDescription
            }
            isProcessing = false
        }
    }
}

// MARK: - Tool 7: Privacy EXIF Strip Workspace

struct PrivacyExifWorkspaceView: View {
    let tool: PixelToolItem
    @State private var isBusy = false

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var report: PhotoMetadataReport?
    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItem, matching: .images, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: sourceURL != nil,
                    emptyText: "選擇照片檢視隱藏 EXIF / GPS 定位",
                    loadedText: "已讀取照片中繼資料！點擊可更換",
                    detailText: nil,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)

            if let report {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: report.gpsCoordinates != nil ? "location.fill" : "shield.checkmark.fill")
                            .foregroundStyle(report.gpsCoordinates != nil ? .red : .green)
                        Text(report.gpsCoordinates != nil ? "警告：偵測到 GPS 精確座標！" : "未偵測到 GPS 位置資訊")
                            .font(.headline)
                            .foregroundStyle(report.gpsCoordinates != nil ? .red : .primary)
                    }

                    Divider()

                    if report.rawSummary.isEmpty {
                        Text("此照片無額外相機中繼資料。")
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
                title: "一鍵抹除所有隱私資訊並儲存",
                icon: "eye.slash.fill",
                colors: [.indigo, .purple],
                isBusy: isBusy,
                isEnabled: sourceURL != nil && !isBusy
            ) {
                cleanAndSave()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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
        Task {
            do {
                let cleanURL = try await Task.detached { try PrivacyExifEngine.stripMetadata(url: src) }.value
                try await PhotoLibrarySaver.saveImageFile(cleanURL)
                outputURL = cleanURL
                resultMessage = "已徹底清除 GPS 與相機資訊，並將乾淨照片存入相簿！"
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

// MARK: - Tool 8: Stitch & Watermark Workspace

struct PhotoStitchWorkspaceView: View {
    let tool: PixelToolItem
    @State private var isBusy = false

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var imageURLs: [URL] = []
    @State private var direction: StitchDirection = .vertical
    @State private var spacing: Double = 0
    @State private var watermarkText: String = "@PIXEL_BOX"
    @State private var watermarkOpacity: Double = 0.75

    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItems, maxSelectionCount: 15, matching: .images, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: !imageURLs.isEmpty,
                    emptyText: "選擇 1~15 張截圖進行拼接或加浮水印",
                    loadedText: "已選取 \(imageURLs.count) 張圖片",
                    detailText: nil,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 14) {
                Text("拼接方向").font(.headline)
                Picker("Direction", selection: $direction) {
                    ForEach(StitchDirection.allCases) { d in
                        Text(d.rawValue).tag(d)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("圖片間距").font(.subheadline.bold())
                    Spacer()
                    Text("\(Int(spacing)) px").font(.system(.subheadline, design: .monospaced))
                }
                Slider(value: $spacing, in: 0...40, step: 2).tint(.mint)

                Divider()
                Text("右下角浮水印印章 (留空則不加)").font(.headline)
                TextField("輸入浮水印文字…", text: $watermarkText)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Text("浮水印透明度").font(.subheadline.bold())
                    Spacer()
                    Text("\(Int(watermarkOpacity * 100))%").font(.system(.subheadline, design: .monospaced))
                }
                Slider(value: $watermarkOpacity, in: 0.2...1.0, step: 0.05).tint(.mint)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)

            ActionGradientButton(
                title: "合成長圖並存入相簿",
                icon: "rectangle.split.1x2.fill",
                colors: [.mint, .teal],
                isBusy: isBusy,
                isEnabled: !imageURLs.isEmpty && !isBusy
            ) {
                generateStitch()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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
        Task {
            do {
                let out = try await Task.detached {
                    try PhotoStitchWatermarkEngine.stitchAndWatermark(
                        urls: urls, direction: dir, spacing: gap,
                        watermarkText: text, watermarkOpacity: opacity
                    )
                }.value
                try await PhotoLibrarySaver.saveImageFile(out)
                outputURL = out
                resultMessage = "合成完成（\(FormatHelper.fileSizeString(url: out))），已存入相簿！"
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

// MARK: - Tool 9: Images to PDF Workspace

struct ImagesToPDFWorkspaceView: View {
    let tool: PixelToolItem
    @State private var isBusy = false

    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var imageURLs: [URL] = []
    @State private var preset: PDFPagePreset = .a4Fit
    @State private var scanEnhance: Bool = true

    @State private var outputURL: URL?
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $selectedItems, maxSelectionCount: 30, matching: .images, preferredItemEncoding: .current) {
                PickerCardLabel(
                    isLoaded: !imageURLs.isEmpty,
                    emptyText: "選擇要合併成 PDF 的文件或照片",
                    loadedText: "已選取 \(imageURLs.count) 頁圖片",
                    detailText: nil,
                    accent: tool.accentColor
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 14) {
                Text("PDF 頁面版型").font(.headline)
                Picker("Preset", selection: $preset) {
                    ForEach(PDFPagePreset.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("文件掃描增強 (提高對比度使文字更清晰)", isOn: $scanEnhance)
                    .font(.subheadline.bold())
                    .tint(.red)
            }
            .padding(16)
            .iosGlass(cornerRadius: 22)

            ActionGradientButton(
                title: "生成 PDF 文件",
                icon: "doc.richtext.fill",
                colors: [.red, .orange],
                isBusy: isBusy,
                isEnabled: !imageURLs.isEmpty && !isBusy
            ) {
                buildPDF()
            }

            StatusBannerView(resultMessage: resultMessage, errorMessage: errorMessage, shareURL: outputURL)
        }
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
        Task {
            do {
                let pdf = try await Task.detached {
                    try ImagesToPDFEngine.createPDF(urls: urls, preset: page, scanEnhance: enhance)
                }.value
                outputURL = pdf
                resultMessage = "PDF 生成完成（共 \(urls.count) 頁，\(FormatHelper.fileSizeString(url: pdf))），點下方分享或存至「檔案」！"
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

// MARK: - Reusable Workspace UI Components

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
            Text(isLoading ? "讀取影片中…（大檔或 iCloud 影片需要一點時間）" : (isLoaded ? loadedText : emptyText))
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
        Button(action: action) {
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
    let shareURL: URL?

    @State private var showShareSheet = false

    var body: some View {
        VStack(spacing: 10) {
            if let resultMessage {
                Label(resultMessage, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.bold())
                    .multilineTextAlignment(.center)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            if let shareURL {
                Button {
                    showShareSheet = true
                } label: {
                    Label("分享 / 存至檔案 App", systemImage: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .iosGlass(cornerRadius: 14, tint: .blue)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $showShareSheet) {
                    ShareSheet(items: [shareURL])
                }
            }
        }
        .trackSuccess(resultMessage)
    }
}
