import AVKit
import PDFKit
import SwiftUI
import UIKit

// MARK: - Full-screen preview model

enum FullScreenPreviewItem: Identifiable {
    case video(URL)
    case images([URL], startIndex: Int)
    case gif(URL)
    case pdf(URL)

    var id: String {
        switch self {
        case .video(let url):
            return "video:\(url.absoluteString)"
        case .images(let urls, let index):
            return "images:\(urls.map(\.absoluteString).joined(separator: ","))#\(index)"
        case .gif(let url):
            return "gif:\(url.absoluteString)"
        case .pdf(let url):
            return "pdf:\(url.absoluteString)"
        }
    }
}

// MARK: - Full-screen preview sheet

struct FullScreenPreviewSheet: View {
    let item: FullScreenPreviewItem
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int = 0

    init(item: FullScreenPreviewItem) {
        self.item = item
        if case .images(_, let startIndex) = item {
            _currentIndex = State(initialValue: startIndex)
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch item {
            case .video(let url):
                FullScreenVideoPlayer(url: url)
                    .ignoresSafeArea(edges: .bottom)
            case .images(let urls, _):
                if urls.count <= 1, let first = urls.first {
                    ZoomableMediaScrollView {
                        ZoomableImage(url: first)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .ignoresSafeArea()
                } else {
                    TabView(selection: $currentIndex) {
                        ForEach(urls.indices, id: \.self) { index in
                            ZoomableMediaScrollView {
                                ZoomableImage(url: urls[index])
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    .ignoresSafeArea()
                }
            case .gif(let url):
                ZoomableMediaScrollView {
                    AnimatedGIFView(url: url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .ignoresSafeArea()
            case .pdf(let url):
                PDFPreview(url: url)
                    .ignoresSafeArea(edges: .bottom)
            }

            // Top-right close button
            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("關閉"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - AVKit video player with play/scrub controls

private struct FullScreenVideoPlayer: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .onAppear {
            let avPlayer = AVPlayer(url: url)
            player = avPlayer
            avPlayer.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

// MARK: - Pinch-zoom & double-tap zoom container (UIScrollView)

struct ZoomableMediaScrollView<Content: View>: UIViewControllerRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> ZoomContainerViewController<Content> {
        let vc = ZoomContainerViewController(rootView: content)
        vc.scrollView.delegate = context.coordinator
        context.coordinator.zoomView = vc.hostingController.view
        return vc
    }

    func updateUIViewController(_ uiViewController: ZoomContainerViewController<Content>, context: Context) {
        uiViewController.hostingController.rootView = content
        context.coordinator.zoomView = uiViewController.hostingController.view
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var zoomView: UIView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            zoomView
        }
    }
}

final class ZoomContainerViewController<Content: View>: UIViewController {
    let scrollView = UIScrollView()
    let hostingController: UIHostingController<Content>

    init(rootView: Content) {
        self.hostingController = UIHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        addChild(hostingController)
        let hostedView = hostingController.view!
        hostedView.backgroundColor = .clear
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hostedView)
        hostingController.didMove(toParent: self)

        NSLayoutConstraint.activate([
            hostedView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hostedView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hostedView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            hostedView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.05 {
            scrollView.setZoomScale(1.0, animated: true)
            return
        }
        let targetScale: CGFloat = 2.5
        let tapPoint = recognizer.location(in: hostingController.view)
        let width = scrollView.bounds.width / targetScale
        let height = scrollView.bounds.height / targetScale
        let zoomRect = CGRect(
            x: tapPoint.x - width / 2,
            y: tapPoint.y - height / 2,
            width: width,
            height: height
        )
        scrollView.zoom(to: zoomRect, animated: true)
    }
}
