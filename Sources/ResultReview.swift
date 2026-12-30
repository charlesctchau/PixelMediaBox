import AVKit
import PDFKit
import SwiftUI
import UIKit

// MARK: - Output kind detection

enum OutputKind {
    case video, gif, image, pdf, audio, other

    init(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "mov", "mp4", "m4v": self = .video
        case "gif": self = .gif
        case "jpg", "jpeg", "png", "heic", "heif", "tiff": self = .image
        case "pdf": self = .pdf
        case "m4a", "wav", "mp3", "aac": self = .audio
        default: self = .other
        }
    }

    var canSaveToPhotos: Bool { [.video, .gif, .image].contains(self) }
}

struct ShareRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
}

// MARK: - Review card: preview, then Save / Share / Discard

struct ResultReviewCard: View {
    let message: String?
    let outputs: [URL]
    var onDiscard: (() -> Void)?

    @EnvironmentObject private var session: WorkspaceSession
    @State private var saved = false
    @State private var saving = false
    @State private var saveError: String?
    // The sheet payload travels with the presentation, so it can never be read stale.
    @State private var shareRequest: ShareRequest?
    @State private var confirmDiscard = false
    @State private var successToken = 0
    @State private var isQuickSending = false
    @State private var quickSendProgress: Double = 0
    @State private var quickSendURL: URL?
    @State private var showQuickSendShare = false
    @State private var quickSendTask: Task<Void, Never>?

    private var kind: OutputKind { OutputKind(outputs[0]) }

    private var compatibleNextTools: [(kind: ToolKind, title: String, icon: String)] {
        switch kind {
        case .video:
            return [
                (.speed, L("縮時・慢動作・變速"), "hare.fill"),
                (.compress, L("影片體積壓縮"), "arrow.down.right.and.arrow.up.left"),
                (.cropRotate, L("畫面裁切旋轉"), "crop.rotate"),
                (.audioGif, L("提取音訊 / GIF"), "waveform"),
                (.trimMerge, L("快速剪輯合併"), "scissors"),
                (.stickerMaker, L("動態貼圖工廠"), "face.smiling.inverse")
            ].filter { $0.kind != .stickerMaker || FeatureFlags.stickerTool }
        case .image:
            return [
                (.privacyExif, L("隱私 EXIF 清除"), "eye.slash.fill"),
                (.batchPhoto, L("批次壓縮縮放"), "photo.stack.fill"),
                (.stitchWatermark, L("長圖拼接浮水印"), "rectangle.split.1x2.fill"),
                (.imagesToPDF, L("圖片轉 PDF"), "doc.richtext.fill")
            ]
        default:
            return []
        }
    }

    private var isAnimatedSticker: Bool {
        outputs.count == 2
            && outputs[0].pathExtension.lowercased() == "png"
            && outputs[1].pathExtension.lowercased() == "gif"
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.orange)
                Text(message ?? L("完成！")).font(.subheadline.bold())
                Spacer()
            }

            // Video previews already play in the tool's preview card above.
            if kind != .video {
                ResultPreviewView(outputs: outputs, kind: kind, isAnimatedSticker: isAnimatedSticker)
            }

            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                if kind.canSaveToPhotos {
                    actionButton(saved ? L("已存入相簿") : (saving ? L("儲存中…") : L("存入相簿")),
                                 icon: saved ? "checkmark.circle.fill" : "square.and.arrow.down",
                                 tint: saved ? .green : .blue) {
                        save()
                    }
                    .disabled(saved || saving)
                }
                if isAnimatedSticker {
                    actionButton(L("分享 GIF"), icon: "square.and.arrow.up", tint: .purple) {
                        shareRequest = ShareRequest(urls: [outputs[1]])
                    }
                    actionButton(L("分享 APNG"), icon: "square.and.arrow.up", tint: .indigo) {
                        shareRequest = ShareRequest(urls: [outputs[0]])
                    }
                } else {
                    actionButton(kind.canSaveToPhotos ? L("分享") : L("分享 / 存至檔案"),
                                 icon: "square.and.arrow.up", tint: .purple) {
                        shareRequest = ShareRequest(urls: outputs)
                    }
                }
                if onDiscard != nil {
                    actionButton(L("捨棄"), icon: "trash", tint: .red) {
                        if saved { discard() } else { confirmDiscard = true }
                    }
                }
            }

            if isAnimatedSticker {
                Text(L("分享 GIF / APNG 會以圖片或影片訊息傳送；要當貼圖使用，請加入貼圖包後按「加入 WhatsApp」。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if kind == .video || !compatibleNextTools.isEmpty {
                HStack(spacing: 10) {
                    if kind == .video {
                        actionButton(
                            isQuickSending ? L("壓縮中…") : L("傳訊快送"),
                            icon: "paperplane.fill",
                            tint: .teal
                        ) {
                            startQuickSend()
                        }
                        .disabled(isQuickSending)
                    }

                    if !compatibleNextTools.isEmpty {
                        Menu {
                            ForEach(compatibleNextTools, id: \.kind) { next in
                                Button {
                                    session.markResultHandled()
                                    session.onChainToTool?(next.kind, outputs)
                                } label: {
                                    Label(next.title, systemImage: next.icon)
                                }
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "arrow.right.circle.fill").font(.headline)
                                Text(L("繼續處理 →"))
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .iosGlass(cornerRadius: 14, tint: .indigo)
                        }
                        .buttonStyle(.plain)
                        .disabled(isQuickSending)
                    }
                }
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 20, tint: .green)
        .preference(
            key: BusyStateKey.self,
            value: isQuickSending ? BusyState(progress: quickSendProgress, colors: [.green, .mint]) : nil
        )
        .sheet(item: $shareRequest) { request in
            ShareSheet(items: request.urls) { completed in
                if completed {
                    session.markResultHandled()
                    successToken += 1
                }
            }
        }
        .sheet(isPresented: $showQuickSendShare) {
            if let quickSendURL {
                ShareSheet(items: [quickSendURL]) { completed in
                    if completed {
                        session.markResultHandled()
                        successToken += 1
                    }
                }
            }
        }
        .confirmationDialog(L("捨棄這個結果？尚未儲存的檔案會被刪除。"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(L("捨棄"), role: .destructive) { discard() }
            Button(L("取消"), role: .cancel) {}
        }
        .trackSuccess(successToken)
        .preference(key: ResultShownKey.self, value: outputs.first)
        .onAppear {
            session.registerResult(outputs: outputs, canSaveToPhotos: kind.canSaveToPhotos) {
                discard()
            }
        }
        .onDisappear {
            quickSendTask?.cancel()
            session.clearResult()
        }
        .onChange(of: outputs) { _, newOutputs in
            saved = false
            saveError = nil
            guard let first = newOutputs.first else {
                session.clearResult()
                return
            }
            session.registerResult(outputs: newOutputs, canSaveToPhotos: OutputKind(first).canSaveToPhotos) {
                discard()
            }
        }
    }

    private func save() {
        saving = true
        saveError = nil
        Task {
            do {
                if kind == .video {
                    for u in outputs { try await PhotoLibrarySaver.saveVideo(u) }
                } else if isAnimatedSticker {
                    // Save the GIF fallback to Photos so animation is preserved in the library.
                    try await PhotoLibrarySaver.saveImageFiles([outputs[1]])
                } else {
                    try await PhotoLibrarySaver.saveImageFiles(outputs)
                }
                saved = true
                session.markResultHandled()
                successToken += 1
                HapticFeedback.notify(.success)
            } catch {
                saveError = error.localizedDescription
                HapticFeedback.notify(.error)
            }
            saving = false
        }
    }

    private func discard() {
        HapticFeedback.notify(.warning)
        for u in outputs { try? FileManager.default.removeItem(at: u) }
        session.clearResult()
        onDiscard?()
    }

    private func startQuickSend() {
        guard let src = outputs.first, !isQuickSending else { return }
        isQuickSending = true
        quickSendProgress = 0
        saveError = nil
        let task = Task {
            do {
                let out = try await VideoCompressEngine.compress(
                    source: src, codec: .h264, quality: .balanced
                ) { p in
                    Task { @MainActor in quickSendProgress = p }
                }
                quickSendURL = out
                showQuickSendShare = true
            } catch is CancellationError {
                // User cancelled quick send compression.
            } catch {
                saveError = error.localizedDescription
            }
            isQuickSending = false
            quickSendTask = nil
            session.endExport()
        }
        quickSendTask = task
        session.beginExport { task.cancel() }
    }

    private func actionButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.headline)
                Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .iosGlass(cornerRadius: 14, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Per-type previews

struct ResultPreviewView: View {
    let outputs: [URL]
    let kind: OutputKind
    var isAnimatedSticker: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var fullScreenItem: FullScreenPreviewItem?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if isAnimatedSticker {
                    AnimatedGIFView(url: outputs[0])
                        .frame(width: 220, height: 220)
                        .background(CheckerboardBackground())
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            fullScreenItem = .gif(outputs[0])
                        }
                } else {
                    switch kind {
                case .gif:
                    AnimatedGIFView(url: outputs[0])
                        .frame(height: 240)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            fullScreenItem = .gif(outputs[0])
                        }
                case .image:
                    if outputs.count == 1 {
                        ZoomableImage(url: outputs[0])
                            .frame(height: 300)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                fullScreenItem = .images(outputs, startIndex: 0)
                            }
                    } else {
                        TabView {
                            ForEach(outputs.indices, id: \.self) { idx in
                                ZoomableImage(url: outputs[idx])
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        fullScreenItem = .images(outputs, startIndex: idx)
                                    }
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .always))
                        .frame(height: 300)
                    }
                case .pdf:
                    PDFPreview(url: outputs[0])
                        .allowsHitTesting(false)
                        .frame(height: 360)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            fullScreenItem = .pdf(outputs[0])
                        }
                case .audio:
                    VideoPlayer(player: AVPlayer(url: outputs[0]))
                        .frame(height: 64)
                case .video, .other:
                    EmptyView()
                }
                }
            }

                if kind == .gif || kind == .image || kind == .pdf {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fullScreenCover(item: $fullScreenItem) { item in
            FullScreenPreviewSheet(item: item)
        }
    }
}

struct ZoomableImage: View {
    let url: URL
    var body: some View {
        if let img = UIImage(contentsOfFile: url.path) {
            Image(uiImage: img).resizable().scaledToFit()
        } else {
            Text(L("無法預覽圖片")).font(.caption)
        }
    }
}

/// Pure SwiftUI GIF player: decodes frames once, then steps through them on a timeline.
struct AnimatedGIFView: View {
    let url: URL
    @State private var frames: [UIImage] = []
    @State private var frameDuration: Double = 0.1

    var body: some View {
        Group {
            if frames.isEmpty {
                ProgressView()
            } else {
                TimelineView(.periodic(from: .now, by: frameDuration)) { ctx in
                    let i = Int(ctx.date.timeIntervalSinceReferenceDate / frameDuration) % frames.count
                    Image(uiImage: frames[i])
                        .resizable()
                        .scaledToFit()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            let decoded = await Task.detached { Self.decode(url) }.value
            frames = decoded.frames
            frameDuration = decoded.delay
        }
    }

    /// Frame delay of a GIF, APNG or animated WebP.
    nonisolated private static func frameDelay(_ props: [CFString: Any]) -> Double? {
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            return (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            return (webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                ?? (webp[kCGImagePropertyWebPDelayTime] as? Double)
        }
        let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        return (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            ?? (png?[kCGImagePropertyAPNGDelayTime] as? Double)
    }

    nonisolated static func decode(_ url: URL) -> (frames: [UIImage], delay: Double) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return ([], 0.1) }
        var frames: [UIImage] = []
        var delay = 0.1
        for i in 0..<CGImageSourceGetCount(src) {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            if i == 0,
               let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any],
               let d = frameDelay(props) {
                delay = max(0.02, d)
            }
            frames.append(UIImage(cgImage: cg))
        }
        return (frames, delay)
    }
}

struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .clear
        v.document = PDFDocument(url: url)
        return v
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}

struct ResultShownKey: PreferenceKey {
    static let defaultValue: URL? = nil
    static func reduce(value: inout URL?, nextValue: () -> URL?) {
        value = value ?? nextValue()
    }
}

/// Subtle checkerboard pattern so transparent sticker edges are clearly visible.
struct CheckerboardBackground: View {
    var tileSize: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let cols = Int(ceil(size.width / tileSize))
            let rows = Int(ceil(size.height / tileSize))
            for r in 0..<rows {
                for c in 0..<cols {
                    let isEven = (r + c).isMultiple(of: 2)
                    let color = isEven ? Color.gray.opacity(0.18) : Color.gray.opacity(0.06)
                    let rect = CGRect(x: CGFloat(c) * tileSize, y: CGFloat(r) * tileSize, width: tileSize, height: tileSize)
                    context.fill(Path(rect), with: .color(color))
                }
            }
        }
    }
}
