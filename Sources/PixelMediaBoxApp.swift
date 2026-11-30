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
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                withAnimation(.easeOut(duration: 0.4)) { showSplash = false }
            }
        }
    }
}

/// Matches the static launch screen (same color + logo), then animates the brand in.
struct SplashView: View {
    @State private var appear = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            VStack(spacing: 18) {
                Image("LaunchLogo")
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 189)   // matches LaunchLogo @1x so launch -> splash has no jump
                    .scaleEffect(appear ? 1.0 : 0.85)
                    .rotationEffect(.degrees(appear ? 0 : -6))
                Text("BANANA2ND PIXEL")
                    .font(.system(size: 26, weight: .black, design: .monospaced))
                    .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.25))
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear ? 0 : 12)
                Text("0 ADS • 0 SUBSCRIPTION • 0 TRACKING")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .opacity(appear ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { appear = true }
        }
    }
}
