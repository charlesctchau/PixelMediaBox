import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Local sticker pack (Application Support) and WhatsApp export

struct StickerPack: Codable, Identifiable {
    var identifier: String = UUID().uuidString
    var name: String = ""
    /// File names of the animated WebP stickers, in pack order.
    var stickers: [String] = []

    var id: String { identifier }
}

private struct StickerLibrary: Codable {
    var packs: [StickerPack] = [StickerPack()]
    var currentID = ""
    /// Numbers the automatically named packs.
    var serial = 0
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

    @Published private var library: StickerLibrary

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("library.json") }

    init() {
        folder = URL.applicationSupportDirectory.appendingPathComponent("StickerPack", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var loaded = (try? Data(contentsOf: folder.appendingPathComponent("library.json")))
            .flatMap { try? JSONDecoder().decode(StickerLibrary.self, from: $0) }
        // Builds up to 2026123101 stored a single pack.
        if loaded == nil, let data = try? Data(contentsOf: folder.appendingPathComponent("pack.json")),
           let old = try? JSONDecoder().decode(StickerPack.self, from: data) {
            loaded = StickerLibrary(packs: [old])
        }
        var library = loaded ?? StickerLibrary()
        if library.packs.isEmpty { library.packs = [StickerPack()] }
        for i in library.packs.indices {
            let base = folder
            library.packs[i].stickers.removeAll { !FileManager.default.fileExists(atPath: base.appendingPathComponent($0).path) }
        }
        self.library = library
    }

    var packs: [StickerPack] { library.packs }
    private var index: Int { library.packs.firstIndex { $0.id == library.currentID } ?? library.packs.count - 1 }
    /// The pack shown in the card and sent to WhatsApp.
    var pack: StickerPack { library.packs[index] }
    var isFull: Bool { pack.stickers.count >= Self.maxStickers }

    func url(for sticker: String) -> URL { folder.appendingPathComponent(sticker) }

    func select(_ id: String) {
        library.currentID = id
        save()
    }

    func add(_ webp: Data) throws {
        guard !isFull else { return }
        let file = try write(webp)
        library.packs[index].stickers.append(file)
        save()
    }

    /// Creates and selects a new pack. Without a name it is numbered "B2nd 貼圖 N".
    func createPack(name: String, stickers: [Data]) throws {
        var pack = StickerPack()
        pack.stickers = try stickers.map(write)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            library.serial += 1
            pack.name = L("B2nd 貼圖 %@", String(library.serial))
        } else {
            pack.name = String(trimmed.prefix(128))
        }
        library.packs.removeAll { $0.stickers.isEmpty }
        library.packs.append(pack)
        library.currentID = pack.id
        save()
    }

    private func write(_ webp: Data) throws -> String {
        let file = UUID().uuidString + ".webp"
        try webp.write(to: url(for: file), options: .atomic)
        return file
    }

    func remove(_ sticker: String) {
        try? FileManager.default.removeItem(at: url(for: sticker))
        library.packs[index].stickers.removeAll { $0 == sticker }
        save()
    }

    func deleteCurrentPack() {
        for sticker in pack.stickers { try? FileManager.default.removeItem(at: url(for: sticker)) }
        library.packs.remove(at: index)
        if library.packs.isEmpty { library.packs = [StickerPack()] }
        library.currentID = library.packs[library.packs.count - 1].id
        save()
    }

    func rename(_ name: String) {
        guard pack.name != name else { return }
        library.packs[index].name = String(name.prefix(128))
        save()
    }

    private func save() {
        try? JSONEncoder().encode(library).write(to: indexURL, options: .atomic)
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

    static var isWhatsAppInstalled: Bool {
        URL(string: "whatsapp://").map { UIApplication.shared.canOpenURL($0) } ?? false
    }

    /// Hands the pack to WhatsApp through the pasteboard (local only, expires after 60 s).
    func sendToWhatsApp() throws {
        guard Self.isWhatsAppInstalled,
              let open = URL(string: "whatsapp://stickerPack") else { throw WhatsAppExportError.notInstalled }
        let payload = try whatsAppPayload()
        UIPasteboard.general.setItems(
            [[Self.pasteboardType: payload]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)]
        )
        UIApplication.shared.open(open)
    }
}
