import SwiftUI
import UIKit

// MARK: - Sticker pack card: name, stickers, tray icon and "Add to WhatsApp"

struct StickerPackCard: View {
    @ObservedObject var store: StickerPackStore
    let tint: Color

    @State private var name = ""
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    var body: some View {
        let count = store.pack.stickers.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let tray = store.trayImage().flatMap(UIImage.init(data:)) {
                    Image(uiImage: tray)
                        .resizable()
                        .frame(width: 32, height: 32)
                        .background(CheckerboardBackground(tileSize: 6))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityLabel(L("貼圖包圖示"))
                }
                Text(L("我的貼圖包")).font(.subheadline.bold())
                Spacer()
                if store.packs.count > 1 { packMenu }
                Text("\(count) / \(StickerPackStore.maxStickers)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(L("貼圖包名稱")).font(.caption).foregroundStyle(.secondary)
            TextField(L("例如：我的 B2nd 貼圖"), text: $name)
                .textFieldStyle(.roundedBorder)
                .doneSubmit()
                .onChange(of: name) { _, value in store.rename(value) }

            if count > 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.pack.stickers, id: \.self) { sticker in
                            thumbnail(sticker)
                        }
                    }
                }
            }

            if count >= StickerPackStore.minStickers {
                Button {
                    errorMessage = nil
                    do {
                        try store.sendToWhatsApp()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                } label: {
                    Label(L("加入 WhatsApp"), systemImage: "plus.message.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .iosGlass(cornerRadius: 14, tint: .green)
                }
                .buttonStyle(.plain)
            } else {
                Text(L("再做 %@ 張即可加入 WhatsApp", String(StickerPackStore.minStickers - count)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(14)
        .iosGlass(cornerRadius: 18, tint: tint)
        .onAppear { name = store.pack.name }
        .onChange(of: store.pack.id) { _, _ in
            name = store.pack.name
            errorMessage = nil
        }
        .confirmationDialog(L("刪除這個貼圖包？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("刪除貼圖包"), role: .destructive) { store.deleteCurrentPack() }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private var packMenu: some View {
        Menu {
            ForEach(store.packs) { pack in
                Button {
                    store.select(pack.id)
                } label: {
                    Label(pack.name.isEmpty ? L("我的貼圖包") : pack.name,
                          systemImage: pack.id == store.pack.id ? "checkmark" : "square.stack")
                }
            }
            Button(L("刪除貼圖包"), systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Label(L("切換"), systemImage: "square.stack.3d.up")
                .font(.caption.bold())
        }
    }

    private func thumbnail(_ sticker: String) -> some View {
        Group {
            // First frame only: animating up to 30 full-size stickers would cost too much memory.
            if let image = UIImage(contentsOfFile: store.url(for: sticker).path)?
                .preparingThumbnail(of: CGSize(width: 216, height: 216)) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "questionmark")
            }
        }
            .frame(width: 72, height: 72)
            .background(CheckerboardBackground(tileSize: 8))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button {
                    HapticFeedback.selection()
                    store.remove(sticker)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("移除貼圖"))
            }
    }
}
