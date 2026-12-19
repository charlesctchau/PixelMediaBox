import AVFoundation
import SwiftUI
import UIKit

// MARK: - Muted looping video preview (no controls)

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct LoopingPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {}
}

@MainActor
final class LoopingPlayerModel: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private(set) var url: URL?

    func load(_ url: URL) {
        guard url != self.url else { return }
        self.url = url
        player.removeAllItems()
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
    }

    /// Plays at the requested rate; supports slow-mo (0.25x+) and fast-forward (up to 32x).
    func play(rate: Double) {
        let canFast = player.currentItem?.canPlayFastForward ?? false
        let canSlow = player.currentItem?.canPlaySlowForward ?? true
        let r: Float
        if rate < 1.0 {
            r = Float(canSlow ? max(0.25, rate) : max(0.5, rate))
        } else {
            r = Float(canFast ? min(rate, 32) : min(rate, 2))
        }
        player.defaultRate = r
        player.play()
    }

    func stop() { player.pause() }
}

/// Live preview of a picked video. `rate` previews speed changes in real time.
struct LivePreviewCard: View {
    let url: URL
    var rate: Double = 1
    var label: String = L("預覽")
    var aspectCrop: CGFloat? = nil
    var rotationDegrees: Int = 0
    var mirror: Bool = false
    var isResult: Bool = false

    @StateObject private var model = LoopingPlayerModel()
    @State private var fullScreenItem: FullScreenPreviewItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: isResult ? "checkmark.seal.fill" : "play.tv.fill")
                    .foregroundStyle(isResult ? .green : .primary)
                Text(isResult ? L("輸出結果預覽（尚未儲存，請到下方選擇）") : label).font(.caption.bold())
                Spacer()
                if !SpeedFormat.matches(rate, 1.0) && !isResult {
                    Text(L("%@x 即時預覽", "\(SpeedFormat.valueString(rate))"))
                        .font(.system(.caption2, design: .monospaced)).bold()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.25))
                        .clipShape(Capsule())
                }
            }
            ZStack {
                LoopingPlayerView(player: model.player)
                    .rotationEffect(.degrees(Double(rotationDegrees)))
                    .scaleEffect(x: mirror ? -1 : 1, y: 1)
                if let aspectCrop {
                    CropGuideOverlay(ratio: aspectCrop)
                }
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Color.black.opacity(0.45), in: Circle())
                            .padding(8)
                    }
                }
            }
            .frame(height: 220)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                model.stop()
                fullScreenItem = .video(url)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("全螢幕預覽"))
        }
        .padding(12)
        .iosGlass(cornerRadius: 20, tint: isResult ? .green : .white)
        .animation(.easeInOut, value: isResult)
        .fullScreenCover(item: $fullScreenItem, onDismiss: {
            model.play(rate: rate)
        }) { item in
            FullScreenPreviewSheet(item: item)
        }
        .onAppear {
            model.load(url)
            model.play(rate: rate)
        }
        .onChange(of: url) { _, new in
            model.load(new)
            model.play(rate: rate)
        }
        .onChange(of: rate) { _, new in model.play(rate: new) }
        .onDisappear { model.stop() }
    }
}

/// Dims everything outside a centered rectangle of the given aspect ratio.
struct CropGuideOverlay: View {
    let ratio: CGFloat

    var body: some View {
        GeometryReader { geo in
            let box = geo.size
            let w = min(box.width, box.height * ratio)
            let h = w / ratio
            let rect = CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
            ZStack {
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: box))
                    p.addRect(rect)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                Rectangle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .foregroundStyle(.yellow)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Big animated progress panel shown while a tool is working

struct BusyProgressPanel: View {
    let progress: Double?
    let colors: [Color]
    var onCancel: (() -> Void)? = nil

    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let quips = [
        L("BananaTheSecond 正在全力加工中…"),
        L("像素小精靈搬運影格中…"),
        L("請勿鎖屏，香蕉正在變身！"),
        L("本機運算中，0 位元上傳雲端"),
        L("快好了…BananaTheSecond 在擦汗")
    ]

    private var reducedMotion: Bool { !animationsEnabled || reduceMotion }

    var body: some View {
        TimelineView(.periodic(from: .now, by: reducedMotion ? 2.5 : (1.0 / 30.0))) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let quip = quips[Int(t / 2.5) % quips.count]
            VStack(spacing: 12) {
                PixelMascotView(height: 88, fps: 8)
                    .offset(y: reducedMotion ? 0 : -abs(sin(t * 4)) * 10)   // hop

                if let progress {
                    Text("\(Int(min(1, max(0, progress)) * 100))%")
                        .font(.system(size: 40, weight: .black, design: .monospaced))
                        .contentTransition(.numericText())
                }

                StripedProgressBar(progress: progress, colors: colors, phase: reducedMotion ? 0 : t)
                    .frame(height: 22)

                Text(quip)
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let onCancel {
                    Button {
                        HapticFeedback.impact(.light)
                        onCancel()
                    } label: {
                        Label(L("取消"), systemImage: "xmark.circle.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.red)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .iosGlass(cornerRadius: 14, tint: .red)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .iosGlass(cornerRadius: 22, tint: colors.first ?? .orange)
        }
    }
}

/// Thick capsule bar with moving diagonal stripes; indeterminate when progress is nil.
struct StripedProgressBar: View {
    let progress: Double?
    let colors: [Color]
    let phase: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let p = CGFloat(min(1, max(0, progress ?? 1)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.glassTrackFill(for: colorScheme))
                ZStack {
                    LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    Canvas { ctx, size in
                        let step: CGFloat = 16
                        let shift = CGFloat(phase * 40).truncatingRemainder(dividingBy: step * 2)
                        var x: CGFloat = -size.height - step * 2 + shift
                        while x < size.width + step {
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: size.height))
                            path.addLine(to: CGPoint(x: x + step, y: size.height))
                            path.addLine(to: CGPoint(x: x + step + size.height, y: 0))
                            path.addLine(to: CGPoint(x: x + size.height, y: 0))
                            path.closeSubpath()
                            ctx.fill(path, with: .color(.white.opacity(0.25)))
                            x += step * 2
                        }
                    }
                }
                .frame(width: max(geo.size.height, geo.size.width * p))
                .clipShape(Capsule())
                .animation(.easeOut(duration: 0.25), value: p)
            }
        }
    }
}

// MARK: - Animated pixel mascot (BananaTheSecond)

/// Sprite-style animation: stepped bob, phone wave and an occasional blink.
struct PixelMascotView: View {
    var height: CGFloat = 48
    var fps: Double = 6
    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animationsEnabled && !reduceMotion {
            TimelineView(.periodic(from: .now, by: 1.0 / fps)) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate * fps)
                let bob: [CGFloat] = [0, -1, -2, -1]
                // One sprite pixel in points, so the bob moves in whole pixels.
                let unit = height / 34
                let frame: String = (tick % 24 == 0)
                    ? "PixelBananaBlink"
                    : ((tick / 4) % 2 == 0 ? "PixelBanana" : "PixelBananaWave")
                Image(frame)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(height: height)
                    .offset(y: bob[tick % bob.count] * unit)
            }
        } else {
            Image("PixelBanana")
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .frame(height: height)
        }
    }
}

// MARK: - Floating busy overlay plumbing

struct BusyState: Equatable {
    let progress: Double?
    let colors: [Color]
}

struct BusyStateKey: PreferenceKey {
    static let defaultValue: BusyState? = nil
    static func reduce(value: inout BusyState?, nextValue: () -> BusyState?) {
        value = value ?? nextValue()
    }
}

private struct FloatingBusyOverlayModifier: ViewModifier {
    var onClose: (() -> Void)?
    var onCancel: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(BusyStateKey.self) { state in
            if let state {
                ZStack {
                    Color.black.opacity(colorScheme == .dark ? 0.55 : 0.25).ignoresSafeArea()
                    BusyProgressPanel(progress: state.progress, colors: state.colors, onCancel: onCancel)
                        .padding(.horizontal, 32)
                    if let onClose {
                        VStack {
                            HStack {
                                Spacer()
                                Button(L("關閉")) { onClose() }
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .iosGlass(cornerRadius: 12)
                            }
                            .padding(18)
                            Spacer()
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

extension View {
    /// Shows the busy panel floating in the center of this view while any child reports work.
    func floatingBusyOverlay(onClose: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) -> some View {
        modifier(FloatingBusyOverlayModifier(onClose: onClose, onCancel: onCancel))
    }
}

func isVideoFile(_ url: URL) -> Bool {
    ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
}
