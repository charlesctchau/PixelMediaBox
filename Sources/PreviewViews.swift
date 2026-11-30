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

    /// Plays at the requested rate; fast rates need canPlayFastForward on the current item.
    func play(rate: Double) {
        let canFast = player.currentItem?.canPlayFastForward ?? false
        let r = Float(canFast ? min(rate, 32) : min(rate, 2))
        player.defaultRate = max(0.5, r)
        player.play()
    }

    func stop() { player.pause() }
}

/// Live preview of a picked video. `rate` previews speed changes in real time.
struct LivePreviewCard: View {
    let url: URL
    var rate: Double = 1
    var label: String = "預覽"
    var aspectCrop: CGFloat? = nil
    var rotationDegrees: Int = 0
    var mirror: Bool = false

    @StateObject private var model = LoopingPlayerModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "play.tv.fill")
                Text(label).font(.caption.bold())
                Spacer()
                if rate != 1 {
                    Text("\(Int(rate))x 即時預覽")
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
            }
            .frame(height: 220)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(12)
        .iosGlass(cornerRadius: 20)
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

    private let quips = [
        "香蕉王正在全力加工中…",
        "像素小精靈搬運影格中…",
        "請勿鎖屏，香蕉正在變身！",
        "本機運算中，0 位元上傳雲端",
        "快好了…香蕉王在擦汗"
    ]

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let quip = quips[Int(t / 2.5) % quips.count]
            VStack(spacing: 12) {
                Image("BananaMascot")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 96)
                    .offset(y: -abs(sin(t * 4)) * 14)        // hop
                    .rotationEffect(.degrees(sin(t * 4) * 6)) // wobble

                if let progress {
                    Text("\(Int(min(1, max(0, progress)) * 100))%")
                        .font(.system(size: 40, weight: .black, design: .monospaced))
                        .contentTransition(.numericText())
                }

                StripedProgressBar(progress: progress, colors: colors, phase: t)
                    .frame(height: 22)

                Text(quip)
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                    .animation(.easeInOut, value: quip)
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

    var body: some View {
        GeometryReader { geo in
            let p = CGFloat(min(1, max(0, progress ?? 1)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.35))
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
