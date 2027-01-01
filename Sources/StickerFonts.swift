import CoreText
import UIKit

// MARK: - Apple's downloadable fonts

/// Downloads a font only when the user picks it, and remembers which ones to reactivate.
@MainActor
final class StickerFontStore: ObservableObject {
    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case ready
        case failed
    }

    @Published private var states: [String: State] = [:]
    private static let rememberedKey = "pmb.sticker.fonts"

    private var remembered: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.rememberedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.rememberedKey) }
    }

    func state(_ name: String) -> State { states[name] ?? .notDownloaded }

    /// The name to draw with, once the font is usable.
    func usableName(_ preset: StickerCaptionPreset) -> String? {
        preset.downloadName.flatMap { state($0) == .ready ? $0 : nil }
    }

    /// Fonts fetched earlier are already on the device; each launch only has to activate them.
    func activateRemembered() {
        for name in remembered { fetch(name) }
    }

    func fetch(_ name: String) {
        switch state(name) {
        case .downloading, .ready: return
        case .notDownloaded, .failed: break
        }
        if UIFont(name: name, size: 12) != nil {
            finish(name, success: true)
            return
        }
        states[name] = .downloading(0)
        Task {
            let success = await Self.download(name) { fraction in
                Task { @MainActor in
                    if case .downloading = self.state(name) { self.states[name] = .downloading(fraction) }
                }
            }
            finish(name, success: success)
        }
    }

    private func finish(_ name: String, success: Bool) {
        states[name] = success ? .ready : .failed
        if success { remembered.insert(name) }
    }

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var lastProgress = Date()

        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

        var isFinished: Bool { lock.withLock { continuation == nil } }
        var idleSeconds: TimeInterval { lock.withLock { Date().timeIntervalSince(lastProgress) } }

        func touch() { lock.withLock { lastProgress = Date() } }

        func finish(_ success: Bool) {
            let waiting = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: success)
        }
    }

    private nonisolated static func download(_ name: String, onProgress: @escaping @Sendable (Double) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let request = Request(continuation)
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
            CTFontDescriptorMatchFontDescriptorsWithProgressHandler([descriptor] as CFArray, nil) { state, parameter in
                switch state {
                case .downloading:
                    let percent = (parameter as NSDictionary)[kCTFontDescriptorMatchingPercentage] as? Double ?? 0
                    request.touch()
                    onProgress(percent / 100)
                case .didFinish:
                    request.finish(UIFont(name: name, size: 12) != nil)
                case .didFailWithError:
                    request.finish(false)
                default:
                    break
                }
                // Returning false cancels a request that already timed out.
                return !request.isFinished
            }
            // Offline requests can stall without ever failing.
            Task.detached {
                while !request.isFinished {
                    try? await Task.sleep(for: .seconds(2))
                    if request.idleSeconds > 20 { request.finish(false) }
                }
            }
        }
    }
}
