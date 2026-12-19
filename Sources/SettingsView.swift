import SwiftUI

// MARK: - App Settings Screen

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(AppSettings.appearance) private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage(AppSettings.hapticsEnabled) private var hapticsEnabled: Bool = true
    @AppStorage(AppSettings.animationsEnabled) private var animationsEnabled: Bool = true

    @State private var confirmResetSettings = false
    @State private var didResetSettings = false

    private var appearance: AppAppearance {
        ToolSettings.clampEnum(appearanceRaw, fallback: .system)
    }

    private var preferredScheme: ColorScheme? {
        if let override = UserDefaults.standard.string(forKey: "PMB_APPEARANCE")?.lowercased() {
            if override == "dark" { return .dark }
            if override == "light" { return .light }
        }
        return appearance.colorScheme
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
                        HStack(spacing: 10) {
                            Image(systemName: "gearshape.fill")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            Text(L("設定"))
                                .font(.title2.bold())
                        }
                        Spacer()
                        Button(L("關閉")) { dismiss() }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlass(cornerRadius: 12)
                    }

                    // Appearance card
                    VStack(alignment: .leading, spacing: 12) {
                        Label(L("外觀"), systemImage: "paintbrush.fill")
                            .font(.headline)
                            .foregroundStyle(.primary)

                        HStack(spacing: 8) {
                            ForEach(AppAppearance.allCases) { option in
                                let selected = appearance == option
                                Button {
                                    appearanceRaw = option.rawValue
                                    HapticFeedback.selection()
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: option.iconName)
                                            .font(.headline)
                                            .foregroundStyle(selected ? .orange : .secondary)
                                        Text(L(option.rawValue))
                                            .font(.caption.bold())
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(selected ? Color.orange.opacity(0.24) : Color.glassChipFill(for: colorScheme))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(16)
                    .iosGlass(cornerRadius: 22, tint: .orange)

                    // Haptics & Animations card
                    VStack(alignment: .leading, spacing: 14) {
                        Label(L("互動與動態"), systemImage: "sparkles")
                            .font(.headline)

                        Toggle(isOn: $hapticsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("觸覺回饋"))
                                    .font(.subheadline.bold())
                                Text(L("點擊與完成時提供震動回饋"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)
                        .onChange(of: hapticsEnabled) { _, enabled in
                            if enabled { HapticFeedback.impact(.light) }
                        }

                        Divider()

                        Toggle(isOn: $animationsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("像素動態效果"))
                                    .font(.subheadline.bold())
                                Text(L("關閉可減少像素圖示與啟動畫面動態"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)
                        .onChange(of: animationsEnabled) { _, _ in
                            HapticFeedback.selection()
                        }

                        if reduceMotion {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "figure.walk.motion")
                                    .foregroundStyle(.secondary)
                                Text(L("系統已開啟「減少動態效果」，動畫已自動精簡"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.glassRowFill(for: colorScheme))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(16)
                    .iosGlass(cornerRadius: 22)

                    // Reset all settings card
                    VStack(spacing: 8) {
                        Button {
                            HapticFeedback.impact(.light)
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
                            Text(L("已重設所有設定"))
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }

                    Text("\(AppLinks.brand) • \(versionText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding(20)
            }
        }
        .preferredColorScheme(preferredScheme)
        .confirmationDialog(
            L("要重設所有工具與外觀設定嗎？"),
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
}
