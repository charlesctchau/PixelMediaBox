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

// MARK: - Review card: preview, then Save / Share / Discard

struct ResultReviewCard: View {
    let message: String?
    let outputs: [URL]
    var onDiscard: (() -> Void)?

    @EnvironmentObject private var session: WorkspaceSession
    @State private var saved = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var showShare = false
    @State private var confirmDiscard = false
    @State private var successToken = 0

    private var kind: OutputKind { OutputKind(outputs[0]) }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.orange)
                Text(message ?? L("完成！")).font(.subheadline.bold())
                Spacer()
            }

            // Video previews already play in the tool's preview card above.
            if kind != .video {
                ResultPreviewView(outputs: outputs, kind: kind)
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
                actionButton(kind.canSaveToPhotos ? L("分享") : L("分享 / 存至檔案"),
                             icon: "square.and.arrow.up", tint: .purple) {
                    showShare = true
                }
                if onDiscard != nil {
                    actionButton(L("捨棄"), icon: "trash", tint: .red) {
                        if saved { discard() } else { confirmDiscard = true }
                    }
                }
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 20, tint: .green)
        .sheet(isPresented: $showShare) {
            ShareSheet(items: outputs) { completed in
                if completed {
                    session.markResultHandled()
                    successToken += 1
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
                } else {
                    try await PhotoLibrarySaver.saveImageFiles(outputs)
                }
                saved = true
                session.markResultHandled()
                successToken += 1
            } catch {
                saveError = error.localizedDescription
            }
            saving = false
        }
    }

    private func discard() {
        for u in outputs { try? FileManager.default.removeItem(at: u) }
        session.clearResult()
        onDiscard?()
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

    @State private var fullScreenItem: FullScreenPreviewItem?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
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
        .background(Color.black.opacity(0.06))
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

    nonisolated static func decode(_ url: URL) -> (frames: [UIImage], delay: Double) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return ([], 0.1) }
        var frames: [UIImage] = []
        var delay = 0.1
        for i in 0..<CGImageSourceGetCount(src) {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            if i == 0,
               let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any],
               let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                let d = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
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
