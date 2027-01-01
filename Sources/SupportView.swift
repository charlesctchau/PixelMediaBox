import StoreKit
import SwiftUI

// MARK: - Brand & external links (edit here only)

enum AppLinks {
    static let brand = "BananaTheSecond"
    static let youtube = "https://www.youtube.com/@charlesctchau"
    static let website = "https://www.ctchau.com/"
    static let instagram = "https://ig.me/m/charlesctchau"
    static let facebook = "https://www.facebook.com/charlesctchau"
    static let x = "https://x.com/charlesctchau"
    static let github = "https://github.com/charlesctchau/PixelMediaBox"
    static let isOpenSource = true
    static let appStoreReview = "https://apps.apple.com/app/id6840869616?action=write-review"
}

// MARK: - Success counter, review prompt and one-time support card

enum SupportPrompt {
    static let countKey = "pmb.successCount"
    static let cardShownKey = "pmb.supportCardShown"
    static let reviewThreshold = 3
    static let cardThreshold = 5
}

/// Counts a success each time `token` increases (save or share of a result).
struct SuccessTracker: ViewModifier {
    let token: Int
    @AppStorage(SupportPrompt.countKey) private var successCount = 0
    @AppStorage(SupportPrompt.cardShownKey) private var cardShown = false
    @Environment(\.requestReview) private var requestReview
    @State private var showCard = false

    func body(content: Content) -> some View {
        content
            .onChange(of: token) { old, new in
                guard new > old else { return }
                successCount += 1
                if successCount == SupportPrompt.reviewThreshold {
                    // System decides whether to actually show it (max 3 times / year).
                    requestReview()
                } else if successCount >= SupportPrompt.cardThreshold && !cardShown {
                    cardShown = true
                    showCard = true
                }
            }
            .sheet(isPresented: $showCard) {
                SupportView(isFirstTimeCard: true)
                    .presentationDetents([.medium, .large])
            }
    }
}

extension View {
    func trackSuccess(_ token: Int) -> some View {
        modifier(SuccessTracker(token: token))
    }
}

// MARK: - Support / About page

struct SupportView: View {
    var isFirstTimeCard = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppSettings.appearance) private var appearanceRaw: String = AppAppearance.system.rawValue
    @State private var confirmResetSettings = false
    @State private var didResetSettings = false
    @State private var showLicenses = false

    private var preferredScheme: ColorScheme? {
        if let override = UserDefaults.standard.string(forKey: "PMB_APPEARANCE")?.lowercased() {
            if override == "dark" { return .dark }
            if override == "light" { return .light }
        }
        return ToolSettings.clampEnum(appearanceRaw, fallback: AppAppearance.system).colorScheme
    }

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "v\(v) (\(b))"
    }

    var body: some View {
        ZStack {
            MeshBackdropView().ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Spacer()
                        Button(L("關閉")) { dismiss() }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlass(cornerRadius: 12)
                    }

                    PixelMascotView(height: 110)

                    Text(isFirstTimeCard ? L("嗶嗶！你已經用我完成 5 次任務了！") : L("關於 %@", "\(AppLinks.brand)"))
                        .font(.system(.title3, design: .rounded).bold())
                        .multilineTextAlignment(.center)

                    Text(L("0 廣告、0 訂閱、0 追蹤，全部功能直接使用。\n如果它幫到你，訂閱我的 YouTube 或到 GitHub 看看，就是對我最大的支持！"))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)

                    VStack(spacing: 10) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                            ForEach(SNSLink.all) { link in
                                snsTile(link)
                            }
                        }
                        Button {
                            // Always opens the review page; the system prompt is rate-limited and may not appear.
                            if let u = URL(string: AppLinks.appStoreReview) { openURL(u) }
                        } label: {
                            rowLabel(L("在 App Store 評分"), icon: "star.fill", tint: .orange)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(L("%@ • %@\n所有處理皆在本機完成，不上傳任何檔案", "\(AppLinks.brand)", "\(versionText)"))
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)

                    Button(L("開放原始碼授權")) { showLicenses = true }
                        .font(.caption)

                    VStack(spacing: 6) {
                        Button {
                            confirmResetSettings = true
                        } label: {
                            Label(L("重設所有設定"), systemImage: "arrow.counterclockwise")
                                .font(.subheadline.bold())
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .iosGlass(cornerRadius: 16, tint: .red)
                        }
                        .buttonStyle(.plain)

                        if didResetSettings {
                            Text(L("已重設所有工具設定"))
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
        }
        .preferredColorScheme(preferredScheme)
        .sheet(isPresented: $showLicenses) { LicensesView() }
        .confirmationDialog(
            L("要重設所有工具的記憶設定嗎？"),
            isPresented: $confirmResetSettings,
            titleVisibility: .visible
        ) {
            Button(L("重設所有設定"), role: .destructive) {
                ToolSettings.resetAll()
                HapticFeedback.notify(.success)
                didResetSettings = true
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private func rowLabel(_ title: String, icon: String, tint: Color) -> some View {
        HStack {
            Image(systemName: icon)
            Text(title).font(.headline)
            Spacer()
            Image(systemName: "arrow.up.right").font(.caption)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .iosGlass(cornerRadius: 16, tint: tint)
    }

    @ViewBuilder
    private func snsTile(_ link: SNSLink) -> some View {
        if let u = URL(string: link.url) {
            Button {
                HapticFeedback.impact(.light)
                openURL(u)
            } label: {
                VStack(spacing: 6) {
                    PixelSpriteView(grid: link.grid, palette: link.palette(for: colorScheme), pixelSize: 3.5)
                        .squashStretch(phase: Double(abs(link.id.hashValue % 7)))
                    Text(link.title)
                        .font(.system(.caption2, design: .monospaced)).bold()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .iosGlass(cornerRadius: 16, tint: link.adaptiveTint(for: colorScheme))
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Third-party licenses

struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss

    private func text(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("jf open huninn (SIL Open Font License 1.1)").font(.headline)
                    Text(text("OFL")).font(.caption2.monospaced())
                    Text("Kosugi Maru (Apache License 2.0)").font(.headline)
                    Text(text("Apache-2.0")).font(.caption2.monospaced())
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(L("開放原始碼授權"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("關閉")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - SNS links with generic pixel icons (no official brand logos)

struct SNSLink: Identifiable {
    let id: String
    let title: String
    let url: String
    let tint: Color
    let grid: [String]
    let palette: [Character: Color]

    private static let ink = Color(red: 0.12, green: 0.12, blue: 0.16)

    func palette(for colorScheme: ColorScheme) -> [Character: Color] {
        guard colorScheme == .dark else { return palette }
        var p = palette
        // Lift dark outlines in dark mode while keeping badge fills readable.
        p["K"] = (id == "x")
            ? Color(red: 0.24, green: 0.26, blue: 0.34)
            : Color(red: 0.38, green: 0.42, blue: 0.54)
        return p
    }

    func adaptiveTint(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark && id == "github" {
            return .indigo
        }
        return tint
    }

    static let all: [SNSLink] = [
        SNSLink(
            id: "youtube", title: "YouTube", url: AppLinks.youtube, tint: .red,
            grid: [
                "..K......K..",
                "...K....K...",
                "....K..K....",
                "KKKKKKKKKKKK",
                "KRRRRRRRRRRK",
                "KRRRWRRRRRRK",
                "KRRRWWWRRRRK",
                "KRRRWWWWWRRK",
                "KRRRWWWRRRRK",
                "KRRRWRRRRRRK",
                "KKKKKKKKKKKK",
                "...KK..KK...",
            ],
            palette: ["K": ink, "R": Color(red: 0.93, green: 0.2, blue: 0.2), "W": .white]
        ),
        SNSLink(
            id: "instagram", title: "Instagram", url: AppLinks.instagram, tint: .purple,
            grid: [
                "............",
                "...KKKK.....",
                "KKKKKKKKKKKK",
                "KPPPPPPPPWPK",
                "KPPPKKKKPPPK",
                "KPPKOOOOKPPK",
                "KPPKOWOOKPPK",
                "KPPKOOOOKPPK",
                "KPPPKKKKPPPK",
                "KPPPPPPPPPPK",
                "KKKKKKKKKKKK",
                "............",
            ],
            palette: ["K": ink, "P": Color(red: 0.85, green: 0.3, blue: 0.6),
                      "O": Color(red: 1.0, green: 0.65, blue: 0.3), "W": .white]
        ),
        SNSLink(
            id: "facebook", title: "Facebook", url: AppLinks.facebook, tint: .blue,
            grid: [
                "......KK....",
                ".....KBBK...",
                ".....KBBK...",
                "....KBBK....",
                "KKKKKBBKKKK.",
                "KBBKBBBBBBBK",
                "KBBKBBBBBBK.",
                "KBBKBBBBBBBK",
                "KBBKBBBBBBK.",
                "KBBKBBBBBBBK",
                "KKKKKKKKKKK.",
                "............",
            ],
            palette: ["K": ink, "B": Color(red: 0.25, green: 0.47, blue: 0.95)]
        ),
        SNSLink(
            id: "x", title: "X", url: AppLinks.x, tint: .gray,
            grid: [
                "............",
                ".KKKKKKKKKK.",
                ".KWWKKKKWWK.",
                ".KKWWKKWWKK.",
                ".KKKWWWWKKK.",
                ".KKKKWWKKKK.",
                ".KKKKWWKKKK.",
                ".KKKWWWWKKK.",
                ".KKWWKKWWKK.",
                ".KWWKKKKWWK.",
                ".KKKKKKKKKK.",
                "............",
            ],
            palette: ["K": ink, "W": .white]
        ),
        SNSLink(
            id: "github", title: "GitHub", url: AppLinks.github, tint: .black,
            grid: [
                "KKKKKKKKKKKK",
                "KGGGGGGGGGGK",
                "KKKKKKKKKKKK",
                "KDDDDDDDDDDK",
                "KDWDDDDDDDDK",
                "KDDWDDDDDDDK",
                "KDDDWDDDDDDK",
                "KDDWDDDDDDDK",
                "KDWDDDWWWDDK",
                "KDDDDDDDDDDK",
                "KDDDDDDDDDDK",
                "KKKKKKKKKKKK",
            ],
            palette: ["K": ink, "G": Color(white: 0.7), "D": Color(red: 0.2, green: 0.22, blue: 0.28),
                      "W": Color(red: 0.4, green: 1.0, blue: 0.5)]
        ),
        SNSLink(
            id: "web", title: "ctchau.com", url: AppLinks.website, tint: .yellow,
            grid: [
                ".....KK.....",
                "...KKWWKK...",
                "..KWGWWGWK..",
                ".KGWGWWGWGK.",
                ".KGWGWWGWGK.",
                "KWWWWWWWWWWK",
                "KWWWWWWWWWWK",
                ".KGWGWWGWGK.",
                ".KGWGWWGWGK.",
                "..KWGWWGWK..",
                "...KKWWKK...",
                ".....KK.....",
            ],
            palette: ["K": ink, "G": Color(red: 0.35, green: 0.75, blue: 0.95),
                      "W": Color(red: 1.0, green: 0.85, blue: 0.3)]
        ),
    ]
}
