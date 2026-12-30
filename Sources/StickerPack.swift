import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Local sticker pack (Application Support) and WhatsApp export

struct StickerPack: Codable {
    var identifier: String = UUID().uuidString
    var name: String = ""
    /// File names of the animated WebP stickers, in pack order.
    var stickers: [String] = []
}

enum WhatsAppExportError: LocalizedError {
    case notInstalled
    case invalidSticker
    case trayFailed

    var errorDescription: String? {
        switch self {
        case .notInstalled: return L("尚未安裝 WhatsApp")
        case .invalidSticker: return L("有貼圖檔案無法讀取或超過 500 KB，請移除後重做。")
        case .trayFailed: return L("無法製作貼圖包圖示")
        }
    }
}

@MainActor
final class StickerPackStore: ObservableObject {
    static let minStickers = 3
    static let maxStickers = 30
    static let publisher = "B2nd PixelBox"
    private static let pasteboardType = "net.whatsapp.third-party.sticker-pack"

    @Published private(set) var pack: StickerPack

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("pack.json") }

    init() {
        folder = URL.applicationSupportDirectory.appendingPathComponent("StickerPack", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try? Data(contentsOf: folder.appendingPathComponent("pack.json"))
        pack = saved.flatMap { try? JSONDecoder().decode(StickerPack.self, from: $0) } ?? StickerPack()
        pack.stickers.removeAll { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    var isFull: Bool { pack.stickers.count >= Self.maxStickers }

    func url(for sticker: String) -> URL { folder.appendingPathComponent(sticker) }

    func add(_ webp: Data) throws {
        guard !isFull else { return }
        let file = UUID().uuidString + ".webp"
        try webp.write(to: url(for: file), options: .atomic)
        pack.stickers.append(file)
        save()
    }

    func remove(_ sticker: String) {
        try? FileManager.default.removeItem(at: url(for: sticker))
        pack.stickers.removeAll { $0 == sticker }
        save()
    }

    func rename(_ name: String) {
        pack.name = String(name.prefix(128))
        save()
    }

    private func save() {
        try? JSONEncoder().encode(pack).write(to: indexURL, options: .atomic)
    }

    /// 96x96 PNG made from the first frame of the first sticker.
    func trayImage() -> Data? {
        guard let first = pack.stickers.first,
              let image = UIImage(contentsOfFile: url(for: first).path) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let size = CGSize(width: 96, height: 96)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// The JSON payload of WhatsApp's third-party sticker pack protocol.
    func whatsAppPayload() throws -> Data {
        guard let tray = trayImage(), tray.count <= 50 * 1024 else { throw WhatsAppExportError.trayFailed }
        let stickers = try pack.stickers.map { file -> [String: Any] in
            guard let data = try? Data(contentsOf: url(for: file)), data.count <= StickerCompressor.maxBytes else {
                throw WhatsAppExportError.invalidSticker
            }
            return ["image_data": data.base64EncodedString(), "emojis": ["😀"]]
        }
        let name = pack.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return try JSONSerialization.data(withJSONObject: [
            "identifier": pack.identifier,
            "name": name.isEmpty ? Self.publisher : name,
            "publisher": Self.publisher,
            "tray_image": tray.base64EncodedString(),
            "animated_sticker_pack": true,
            "stickers": stickers,
        ] as [String: Any])
    }

    /// Hands the pack to WhatsApp through the pasteboard (local only, expires after 60 s).
    func sendToWhatsApp() throws {
        guard let check = URL(string: "whatsapp://"), UIApplication.shared.canOpenURL(check),
              let open = URL(string: "whatsapp://stickerPack") else { throw WhatsAppExportError.notInstalled }
        let payload = try whatsAppPayload()
        UIPasteboard.general.setItems(
            [[Self.pasteboardType: payload]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)]
        )
        UIApplication.shared.open(open)
    }
}
