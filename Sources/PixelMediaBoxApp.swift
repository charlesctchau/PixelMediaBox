import SwiftUI

@main
struct PixelMediaBoxApp: App {
    @State private var showSplash = true

    init() {
        // Clear leftovers in tmp off the main thread so large old exports never delay launch.
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            if let files = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
                for f in files { try? fm.removeItem(at: f) }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .preferredColorScheme(.light) // Pastel backdrop is optimized for light mode
            .task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                withAnimation(.easeOut(duration: 0.4)) { showSplash = false }
            }
        }
    }
}

/// White splash with drifting pixel particles; logo position matches the static launch screen.
struct SplashView: View {
    @State private var appear = false

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            PixelParticleField().ignoresSafeArea()
            Image("LaunchPixel")
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .frame(width: 189)   // matches LaunchLogo @1x so launch -> splash has no jump
                .scaleEffect(appear ? 1.0 : 0.9)
            VStack(spacing: 6) {
                Spacer()
                AnimatedBrandTitle(text: "BANANATHESECOND", size: 24)
                Text("PIXEL")
                    .font(.system(size: 16, weight: .black, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("0 ADS • 0 SUBSCRIPTION • 0 TRACKING")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .opacity(appear ? 1 : 0)
            .padding(.bottom, 80)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { appear = true }
        }
    }
}

/// Soft colored square "pixels" floating upward with a gentle twinkle.
struct PixelParticleField: View {
    private struct Particle {
        let x: CGFloat, speed: CGFloat, size: CGFloat, phase: Double, color: Color
    }

    private let particles: [Particle] = {
        var rng = SystemRandomNumberGenerator()
        let colors: [Color] = [.yellow, .orange, .pink, .cyan, .mint, .purple]
        return (0..<46).map { _ in
            Particle(
                x: CGFloat.random(in: 0...1, using: &rng),
                speed: CGFloat.random(in: 0.04...0.12, using: &rng),
                size: [4, 6, 8, 10].randomElement(using: &rng)!,
                phase: Double.random(in: 0...1, using: &rng),
                color: colors.randomElement(using: &rng)!
            )
        }
    }()

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for p in particles {
                    let progress = (CGFloat(t) * p.speed + CGFloat(p.phase)).truncatingRemainder(dividingBy: 1)
                    let y = size.height * (1 - progress)
                    // Snap to a 2pt grid so motion reads as pixel-stepped.
                    let px = (p.x * size.width / 2).rounded() * 2
                    let py = (y / 2).rounded() * 2
                    let alpha = 0.25 + 0.35 * (0.5 + 0.5 * sin(t * 3 + p.phase * 6.28))
                    ctx.fill(Path(CGRect(x: px, y: py, width: p.size, height: p.size)),
                             with: .color(p.color.opacity(alpha)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Monospaced black title whose letters pop in one by one, then glow with a moving rainbow.
struct AnimatedBrandTitle: View {
    let text: String
    var size: CGFloat = 22
    @State private var shown = 0

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 0) {
                ForEach(Array(text.enumerated()), id: \.offset) { i, ch in
                    let visible = i < shown
                    let hue = (Double(i) / Double(max(1, text.count)) + t * 0.15)
                        .truncatingRemainder(dividingBy: 1)
                    Text(String(ch))
                        .font(.system(size: size, weight: .black, design: .monospaced))
                        .foregroundStyle(Color(hue: hue, saturation: 0.75, brightness: 0.85))
                        .scaleEffect(visible ? 1 + 0.06 * sin(t * 4 + Double(i) * 0.6) : 0.2)
                        .opacity(visible ? 1 : 0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.5), value: visible)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .task {
            for i in 1...text.count {
                try? await Task.sleep(nanoseconds: 45_000_000)
                shown = i
            }
        }
    }
}
