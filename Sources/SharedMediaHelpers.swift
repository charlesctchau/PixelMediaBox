import AVFoundation
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Transferable Media Pickers

struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("pick-vid-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

struct PickedImageFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { item in
            SentTransferredFile(item.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "jpg" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("pick-img-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedImageFile(url: dest)
        }
    }
}

// MARK: - Errors

enum MediaBoxError: LocalizedError {
    case noVideoTrack
    case noAudioTrack
    case compositionFailed
    case invalidParameters(String)
    case exportFailed(String)
    case imageLoadFailed
    case photosDenied

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return L("找不到影片軌道")
        case .noAudioTrack:
            return L("此影片沒有音訊軌道")
        case .compositionFailed:
            return L("無法建立媒體處理管線")
        case .invalidParameters(let msg):
            return msg
        case .exportFailed(let msg):
            return L("輸出失敗：%@", "\(msg)")
        case .imageLoadFailed:
            return L("無法讀取圖片檔案")
        case .photosDenied:
            return L("沒有相簿寫入權限，請到「設定 > PixelBox」開啟")
        }
    }
}

// MARK: - Photo Library Saver

enum PhotoLibrarySaver {
    static func saveVideo(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaBoxError.photosDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    static func saveImageFile(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaBoxError.photosDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    static func saveImageFiles(_ urls: [URL]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaBoxError.photosDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls {
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
        }
    }
}

// MARK: - File Import & Chaining Temp Copy Helper

enum FileImportHelper {
    /// Copies security-scoped URLs from `.fileImporter` into the app's temp directory.
    static func copyPickedFiles(_ urls: [URL], prefix: String = "import") throws -> [URL] {
        var copied: [URL] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension
            let name = ext.isEmpty
                ? "\(prefix)-\(UUID().uuidString)"
                : "\(prefix)-\(UUID().uuidString).\(ext)"
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try FileManager.default.copyItem(at: url, to: dest)
            copied.append(dest)
        }
        return copied
    }

    /// Copies local temp URLs for tool-to-tool chaining so closing the previous tool never removes them.
    static func copyTempFiles(_ urls: [URL], prefix: String = "chain") -> [URL] {
        urls.compactMap { url in
            let ext = url.pathExtension
            let name = ext.isEmpty
                ? "\(prefix)-\(UUID().uuidString)"
                : "\(prefix)-\(UUID().uuidString).\(ext)"
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                return dest
            } catch {
                return nil
            }
        }
    }
}

// MARK: - System Share Sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, completed, _, _ in
            onComplete?(completed)
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Formatting Utilities

enum FormatHelper {
    static func fileSizeString(url: URL) -> String {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attr[.size] as? Int64 else {
            return L("未知大小")
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func fileSizeBytes(url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    static func durationString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Export runner (modern API on iOS 18+, legacy fallback below)

enum ExportRunner {
    static func run(
        _ session: AVAssetExportSession,
        to url: URL,
        as fileType: AVFileType,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        if #available(iOS 18.0, *) {
            let watcher = Task {
                for await state in session.states(updateInterval: 0.2) {
                    if case .exporting(let progress) = state {
                        onProgress(progress.fractionCompleted)
                    }
                }
            }
            defer { watcher.cancel() }
            do {
                try await withTaskCancellationHandler {
                    try await session.export(to: url, as: fileType)
                } onCancel: {
                    session.cancelExport()
                }
            } catch {
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: url)
                    throw CancellationError()
                }
                throw MediaBoxError.exportFailed(error.localizedDescription)
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            onProgress(1.0)
        } else {
            session.outputURL = url
            session.outputFileType = fileType
            let poll = Task {
                while !Task.isCancelled {
                    onProgress(Double(session.progress))
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    session.exportAsynchronously { cont.resume() }
                }
            } onCancel: {
                session.cancelExport()
            }
            poll.cancel()
            if Task.isCancelled || session.status == .cancelled {
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            guard session.status == .completed else {
                throw MediaBoxError.exportFailed(session.error?.localizedDescription ?? L("未知錯誤"))
            }
            onProgress(1.0)
        }
    }
}
