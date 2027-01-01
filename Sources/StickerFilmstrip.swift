import AVFoundation
import SwiftUI

// MARK: - Thumbnail strip with a draggable range window

struct StickerFilmstrip: View {
    let url: URL
    let videoDuration: Double
    let length: Double
    @Binding var start: Double
    @Binding var isScrubbing: Bool
    let tint: Color

    @State private var thumbnails: [CGImage] = []
    /// Start time and touch position when the drag began.
    @State private var anchor: (start: Double, x: CGFloat)?

    private static let count = 10

    private var maxStart: Double { max(0, videoDuration - length) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let total = max(videoDuration, 0.1)
            let window = max(24, width * CGFloat(min(length, total) / total))
            let x = maxStart > 0 ? (width - window) * CGFloat(start / maxStart) : 0
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(thumbnails.indices, id: \.self) { i in
                        Image(decorative: thumbnails[i], scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: width / CGFloat(Self.count), height: geo.size.height)
                            .clipped()
                    }
                }
                .frame(width: width, height: geo.size.height, alignment: .leading)
                .background(Color.secondary.opacity(0.2))

                // Dim what is outside the range.
                Color.black.opacity(0.55).frame(width: max(0, x))
                Color.black.opacity(0.55).frame(width: max(0, width - x - window)).offset(x: x + window)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(tint, lineWidth: 3)
                    .frame(width: window)
                    .offset(x: x)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard maxStart > 0, width > window else { return }
                        let perPoint = maxStart / Double(width - window)
                        if anchor == nil {
                            // A touch outside the window first moves it under the finger.
                            let touch = value.startLocation.x
                            let inside = touch >= x && touch <= x + window
                            anchor = (inside ? start : clamp(Double(touch - window / 2) * perPoint), touch)
                            isScrubbing = true
                        }
                        guard let anchor else { return }
                        start = clamp(anchor.start + Double(value.location.x - anchor.x) * perPoint)
                    }
                    .onEnded { _ in
                        anchor = nil
                        isScrubbing = false
                    }
            )
        }
        .frame(height: 52)
        .accessibilityElement()
        .accessibilityLabel(L("片段範圍"))
        .accessibilityValue(String(format: "%.1fs", start))
        .accessibilityAdjustableAction { direction in
            start = clamp(start + (direction == .increment ? 0.5 : -0.5))
        }
        .task(id: "\(url.path)|\(videoDuration)") { await loadThumbnails() }
    }

    private func clamp(_ value: Double) -> Double {
        min(maxStart, max(0, (value * 10).rounded() / 10))
    }

    private func loadThumbnails() async {
        thumbnails = []
        guard videoDuration > 0 else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let times = (0..<Self.count).map {
            CMTime(seconds: (Double($0) + 0.5) * videoDuration / Double(Self.count), preferredTimescale: 600)
        }
        var images: [CGImage] = []
        for await result in generator.images(for: times) {
            if case .success(_, let image, _) = result { images.append(image) }
            if Task.isCancelled { return }
            thumbnails = images
        }
    }
}
