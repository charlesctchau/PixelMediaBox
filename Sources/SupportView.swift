import StoreKit
import SwiftUI

// MARK: - Brand & external links (edit here only)

enum AppLinks {
    static let brand = "Banana2nd"
    static let youtube = "https://www.youtube.com/@charlesctchau"
    static let website = "https://www.ctchau.com/"
    static let instagram = "https://ig.me/m/charlesctchau"
    static let facebook = "https://www.facebook.com/charlesctchau"
    static let x = "https://x.com/charlesctchau"
    // Points to the GitHub profile while the repo is private; switch to the repo URL once public.
    static let github = "https://github.com/charlesctchau"
    static let isOpenSource = false
}

// MARK: - Success counter, review prompt and one-time support card

enum SupportPrompt {
    static let countKey = "pmb.successCount"
    static let cardShownKey = "pmb.supportCardShown"
    static let reviewThreshold = 3
    static let cardThreshold = 5
}

/// Attach once to a view that shows success messages; counts successful exports.
struct SuccessTracker: ViewModifier {
    let resultMessage: String?
    @AppStorage(SupportPrompt.countKey) private var successCount = 0
    @AppStorage(SupportPrompt.cardShownKey) private var cardShown = false
    @Environment(\.requestReview) private var requestReview
    @State private var showCard = false

    func body(content: Content) -> some View {
        content
            .onChange(of: resultMessage) { _, newValue in
                guard newValue != nil else { return }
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
    func trackSuccess(_ resultMessage: String?) -> some View {
        modifier(SuccessTracker(resultMessage: resultMessage))
    }
}

// MARK: - Support / About page

struct SupportView: View {
    var isFirstTimeCard = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview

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
                        Button("關閉") { dismiss() }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlass(cornerRadius: 12)
                    }

                    Image("BananaMascot")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 160)

                    Text(isFirstTimeCard ? "嗶嗶！你已經用我完成 5 次任務了！" : "關於 \(AppLinks.brand)")
                        .font(.system(.title3, design: .rounded).bold())
                        .multilineTextAlignment(.center)

                    Text("這個 App 永久免費：0 廣告、0 訂閱、0 追蹤。\n如果它幫到你，訂閱我的 YouTube 或到 GitHub 看看，就是對我最大的支持！")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)

                    VStack(spacing: 10) {
                        linkButton("訂閱 YouTube 頻道", icon: "play.rectangle.fill", tint: .red, url: AppLinks.youtube)
                        linkButton("GitHub" + (AppLinks.isOpenSource ? " 原始碼・給顆星" : " 作者主頁"),
                                   icon: "chevron.left.forwardslash.chevron.right", tint: .black, url: AppLinks.github)
                        linkButton("作者網站 ctchau.com", icon: "globe", tint: .blue, url: AppLinks.website)
                        HStack(spacing: 10) {
                            socialButton("IG", url: AppLinks.instagram, tint: .purple)
                            socialButton("Facebook", url: AppLinks.facebook, tint: .blue)
                            socialButton("X", url: AppLinks.x, tint: .black)
                        }
                        Button { requestReview() } label: {
                            rowLabel("在 App Store 評分", icon: "star.fill", tint: .orange)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("\(AppLinks.brand) • \(versionText)\n所有處理皆在本機完成，不上傳任何檔案")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                .padding(20)
            }
        }
    }

    @ViewBuilder
    private func linkButton(_ title: String, icon: String, tint: Color, url: String) -> some View {
        if let u = URL(string: url), !url.isEmpty {
            Button { openURL(u) } label: { rowLabel(title, icon: icon, tint: tint) }
                .buttonStyle(.plain)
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
    private func socialButton(_ title: String, url: String, tint: Color) -> some View {
        if let u = URL(string: url) {
            Button { openURL(u) } label: {
                Text(title)
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .iosGlass(cornerRadius: 14, tint: tint)
            }
            .buttonStyle(.plain)
        }
    }
}
