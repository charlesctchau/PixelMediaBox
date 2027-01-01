import SwiftUI

enum ToolKind: String, CaseIterable, Identifiable {
    case speed
    case trimMerge
    case compress
    case cropRotate
    case audioGif
    case batchPhoto
    case privacyExif
    case stitchWatermark
    case imagesToPDF
    case stickerMaker

    var id: String { rawValue }

    static var availableCount: Int { allCases.count - (FeatureFlags.stickerTool ? 0 : 1) }
}

struct PixelToolItem: Identifiable {
    var id: ToolKind { kind }
    let kind: ToolKind
    let title: String
    let subtitle: String
    let funnyTag: String
    let category: ToolCategory
    let icon: PixelIconType
    let accentColor: Color
}

enum ToolCategory: String, CaseIterable {
    case all = "全部裝備"
    case video = "影片魔法"
    case photo = "圖片煉金"
}

struct ActiveToolLaunch: Identifiable {
    let id = UUID()
    let tool: PixelToolItem
    let initialURLs: [URL]
}

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedCategory: ToolCategory = .all
    @State private var activeLaunch: ActiveToolLaunch?
    @State private var pendingLaunch: ActiveToolLaunch?
    @State private var showSupport = false
    @State private var showSettings = false
    @State private var mascotQuote: String = L("0 廣告、0 訂閱！%@ 大本機硬體加速工具已全部解鎖！", String(ToolKind.availableCount))

    private let funnyQuotes = [
        L("0 廣告、0 訂閱！%@ 大本機硬體加速工具已全部解鎖！", String(ToolKind.availableCount)),
        L("其他 App 還要看 30 秒廣告？我連網路線都拔掉了！"),
        L("提示：縮時攝影選「花栗鼠加速」會讓老闆講話變超可愛。"),
        L("別擔心隱私，你的照片連 1 Byte 都不會離開這支 iPhone。")
    ]

    private let tools: [PixelToolItem] = [
        PixelToolItem(
            kind: .speed,
            title: L("縮時・慢動作・變速"),
            subtitle: L("0.25x~64x 慢動作・倒轉・音軌"),
            funnyTag: L("廢話快轉器"),
            category: .video,
            icon: .timelapseRocket,
            accentColor: .orange
        ),
        PixelToolItem(
            kind: .trimMerge,
            title: L("快速剪輯合併"),
            subtitle: L("秒速裁切頭尾・多段影片串接"),
            funnyTag: L("光速剪刀手"),
            category: .video,
            icon: .scissors,
            accentColor: .pink
        ),
        PixelToolItem(
            kind: .compress,
            title: L("影片體積壓縮"),
            subtitle: L("HEVC / H.264・即時預估容量"),
            funnyTag: L("傳訊秒送"),
            category: .video,
            icon: .compressor,
            accentColor: .green
        ),
        PixelToolItem(
            kind: .cropRotate,
            title: L("畫面裁切旋轉"),
            subtitle: L("16:9 / 9:16 / 1:1・鏡像翻轉"),
            funnyTag: L("歪脖子救星"),
            category: .video,
            icon: .cropFrame,
            accentColor: .cyan
        ),
        PixelToolItem(
            kind: .audioGif,
            title: L("提取音訊 / GIF"),
            subtitle: L("轉 M4A/WAV・高畫質動態 GIF"),
            funnyTag: L("迷因工廠"),
            category: .video,
            icon: .musicNote,
            accentColor: .purple
        ),
        PixelToolItem(
            kind: .batchPhoto,
            title: L("批次壓縮縮放"),
            subtitle: L("多圖調整解析度・HEIC/JPG 互轉"),
            funnyTag: L("空間釋放術"),
            category: .photo,
            icon: .batchPhotos,
            accentColor: .yellow
        ),
        PixelToolItem(
            kind: .privacyExif,
            title: L("隱私 EXIF 清除"),
            subtitle: L("檢視相機參數・一鍵抹除 GPS"),
            funnyTag: L("隱形斗篷"),
            category: .photo,
            icon: .ghostPrivacy,
            accentColor: .indigo
        ),
        PixelToolItem(
            kind: .stitchWatermark,
            title: L("長圖拼接浮水印"),
            subtitle: L("對話長截圖拼接・自訂像素印章"),
            funnyTag: L("吃瓜群眾必備"),
            category: .photo,
            icon: .stitchPuzzle,
            accentColor: .mint
        ),
        PixelToolItem(
            kind: .imagesToPDF,
            title: L("圖片轉 PDF"),
            subtitle: L("多圖合併 A4 文件・掃描增強"),
            funnyTag: L("免訂閱掃描儀"),
            category: .photo,
            icon: .pdfScroll,
            accentColor: .red
        ),
        PixelToolItem(
            kind: .stickerMaker,
            title: L("動態貼圖工廠"),
            subtitle: L("影片去背・漫畫風・聊天貼圖"),
            funnyTag: L("貼圖製造機"),
            category: .video,
            icon: .sticker,
            accentColor: .teal
        )
    ]

    var filteredTools: [PixelToolItem] {
        let available = tools.filter { $0.kind != .stickerMaker || FeatureFlags.stickerTool }
        if selectedCategory == .all { return available }
        return available.filter { $0.category == selectedCategory }
    }

    var body: some View {
        ZStack {
            MeshBackdropView()
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            AnimatedBrandTitle(text: "B2ND PIXELBOX")
                            Text(L("100% 離線原生引擎 • %@ 大工具全開", String(ToolKind.availableCount)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                HapticFeedback.impact(.light)
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                                    mascotQuote = funnyQuotes.randomElement() ?? mascotQuote
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "bolt.shield.fill")
                                        .foregroundStyle(.green)
                                    Text("OFFLINE")
                                        .font(.system(.caption2, design: .monospaced))
                                        .bold()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .iosGlass(cornerRadius: 14, tint: .green)
                            }
                            .buttonStyle(.plain)

                            Button {
                                HapticFeedback.impact(.light)
                                showSettings = true
                            } label: {
                                Image(systemName: "gearshape.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                    .padding(9)
                                    .iosGlass(cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("設定"))
                        }
                    }
                    .padding(.top, 8)

                    HStack(spacing: 14) {
                        PixelMascotView(height: 46)
                            .frame(width: 52, height: 52)
                            .padding(6)
                        .background(Color.glassChipFill(for: colorScheme))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("BANANATHESECOND")
                                .font(.system(.caption2, design: .monospaced))
                                .fontWeight(.bold)
                                .foregroundStyle(.orange)
                            Text(mascotQuote)
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .iosGlass(cornerRadius: 22, tint: .orange)
                    .onTapGesture {
                        HapticFeedback.impact(.light)
                        withAnimation(.spring()) {
                            mascotQuote = funnyQuotes.randomElement() ?? mascotQuote
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(ToolCategory.allCases, id: \.self) { category in
                            Button {
                                HapticFeedback.selection()
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                    selectedCategory = category
                                }
                            } label: {
                                Text(L(category.rawValue))
                                    .font(.system(.subheadline, design: .rounded))
                                    .fontWeight(selectedCategory == category ? .bold : .medium)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selectedCategory == category
                                        ? Color.glassSelectedPill(for: colorScheme)
                                        : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(5)
                    .iosGlass(cornerRadius: 18)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 165), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(filteredTools) { tool in
                            Button {
                                HapticFeedback.impact(.light)
                                activeLaunch = ActiveToolLaunch(tool: tool, initialURLs: [])
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        AnimatedPixelIcon(icon: tool.icon, pixelSize: 3.5)
                                        .padding(8)
                                        .background(tool.accentColor.opacity(colorScheme == .dark ? 0.26 : 0.18))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                        Spacer()

                                        Text(tool.funnyTag)
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                            .layoutPriority(1)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(tool.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.2))
                                            .clipShape(Capsule())
                                    }

                                    Text(tool.title)
                                        .font(.system(.headline, design: .rounded))
                                        .foregroundStyle(.primary)

                                    Text(tool.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .iosGlass(cornerRadius: 22, tint: tool.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        showSupport = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "heart.fill")
                                .font(.headline)
                                .foregroundStyle(.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppLinks.isOpenSource
                                     ? "Open Source on GitHub • MIT License"
                                     : L("Made by %@ • 支持作者", "\(AppLinks.brand)"))
                                    .font(.system(.caption, design: .monospaced))
                                    .bold()
                                Text(L("無追蹤 SDK • 全程本機處理"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .iosGlass(cornerRadius: 20)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $showSupport) {
            SupportView()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .task {
            // Screenshot automation: launch with `-PMB_OPEN_TOOL speed`, `-PMB_OPEN_ABOUT YES`, or `-PMB_OPEN_SETTINGS YES`.
            let defaults = UserDefaults.standard
            if let raw = defaults.string(forKey: "PMB_OPEN_TOOL"),
               let tool = tools.first(where: { $0.kind.rawValue == raw }) {
                try? await Task.sleep(nanoseconds: 2_000_000_000)   // let the splash finish
                activeLaunch = ActiveToolLaunch(tool: tool, initialURLs: [])
            } else if defaults.bool(forKey: "PMB_OPEN_ABOUT") {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showSupport = true
            } else if defaults.bool(forKey: "PMB_OPEN_SETTINGS") {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showSettings = true
            }
        }
        .adaptiveToolPresentation(item: $activeLaunch, onDismiss: {
            if let next = pendingLaunch {
                pendingLaunch = nil
                activeLaunch = next
            }
        }) { launch in
            ToolWorkspaceSheet(tool: launch.tool, initialURLs: launch.initialURLs) { nextKind, urls in
                guard let nextTool = tools.first(where: { $0.kind == nextKind }) else { return }
                let copied = FileImportHelper.copyTempFiles(urls, prefix: "chain")
                pendingLaunch = ActiveToolLaunch(tool: nextTool, initialURLs: copied)
                activeLaunch = nil
            }
        }
    }
}

struct ToolWorkspaceSheet: View {
    let tool: PixelToolItem
    var initialURLs: [URL] = []
    var onChain: (ToolKind, [URL]) -> Void = { _, _ in }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.appearance) private var appearanceRaw: String = AppAppearance.system.rawValue
    @StateObject private var session = WorkspaceSession()

    private var preferredScheme: ColorScheme? {
        if let override = UserDefaults.standard.string(forKey: "PMB_APPEARANCE")?.lowercased() {
            if override == "dark" { return .dark }
            if override == "light" { return .light }
        }
        return ToolSettings.clampEnum(appearanceRaw, fallback: AppAppearance.system).colorScheme
    }

    @State private var confirmUnsaved = false
    @State private var confirmCancelExport = false
    @State private var isSavingBeforeClose = false
    @State private var saveBeforeCloseError: String?
    @State private var showShareBeforeClose = false

    var body: some View {
        // The NavigationStack is only there to host the keyboard toolbar.
        NavigationStack {
            sheetContent
                .toolbar(.hidden, for: .navigationBar)
                .keyboardDoneButton()
        }
        .environmentObject(session)
        .preferredColorScheme(preferredScheme)
        .interactiveDismissDisabled(session.shouldBlockDismiss || isSavingBeforeClose)
        .background(SheetDismissAttemptObserver { attemptClose() })
    }

    private var sheetContent: some View {
        ZStack {
            MeshBackdropView().ignoresSafeArea()

            if tool.kind == .stickerMaker {
                // Its preview stays pinned, so the workspace does its own scrolling.
                VStack(spacing: 10) {
                    sheetHeader
                    StickerMakerWorkspaceView(tool: tool, initialURLs: initialURLs)
                }
                .padding([.horizontal, .top], 18)
            } else {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    sheetHeader
                    .id("sheetTop")

                    switch tool.kind {
                    case .speed:
                        SpeedWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .trimMerge:
                        TrimMergeWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .compress:
                        VideoCompressWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .cropRotate:
                        VideoTransformWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .audioGif:
                        AudioGifExtractWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .batchPhoto:
                        PhotoBatchWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .privacyExif:
                        PrivacyExifWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .stitchWatermark:
                        PhotoStitchWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .imagesToPDF:
                        ImagesToPDFWorkspaceView(tool: tool, initialURLs: initialURLs)
                    case .stickerMaker:
                        EmptyView()
                    }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .onPreferenceChange(ResultShownKey.self) { url in
                // Jump back to the top so the result preview and its Save/Discard buttons are visible.
                guard url != nil else { return }
                withAnimation(.easeInOut) { proxy.scrollTo("sheetTop", anchor: .top) }
            }
            }
            }
        }
        .onAppear {
            session.onChainToTool = onChain
        }
        .floatingBusyOverlay(
            onClose: { attemptClose() },
            onCancel: session.isExporting ? { session.cancelRunningExport() } : nil
        )
        .confirmationDialog(
            L("結果尚未儲存，要怎麼處理？"),
            isPresented: $confirmUnsaved,
            titleVisibility: .visible
        ) {
            Button(L("儲存並關閉")) { saveAndClose() }
            Button(L("捨棄"), role: .destructive) {
                session.discardOutputs()
                dismiss()
            }
            Button(L("取消"), role: .cancel) {}
        }
        .confirmationDialog(
            L("正在處理中，確定要取消並關閉嗎？"),
            isPresented: $confirmCancelExport,
            titleVisibility: .visible
        ) {
            Button(L("取消處理並關閉"), role: .destructive) {
                session.cancelRunningExport()
                dismiss()
            }
            Button(L("繼續處理"), role: .cancel) {}
        }
        .sheet(isPresented: $showShareBeforeClose) {
            ShareSheet(items: session.outputs) { completed in
                if completed {
                    session.markResultHandled()
                    dismiss()
                }
            }
        }
        .alert(L("儲存失敗"), isPresented: Binding(
            get: { saveBeforeCloseError != nil },
            set: { if !$0 { saveBeforeCloseError = nil } }
        )) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(saveBeforeCloseError ?? "")
        }
    }

    private var sheetHeader: some View {
        HStack {
            AnimatedPixelIcon(icon: tool.icon, pixelSize: 4)
            VStack(alignment: .leading) {
                Text(tool.title).font(.title2.bold())
                Text(tool.funnyTag).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("關閉")) { attemptClose() }
                .font(.subheadline.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .iosGlass(cornerRadius: 12)
        }
    }

    private func attemptClose() {
        guard !isSavingBeforeClose else { return }
        if session.isExporting {
            confirmCancelExport = true
        } else if session.hasUnsavedResult {
            confirmUnsaved = true
        } else {
            dismiss()
        }
    }

    private func saveAndClose() {
        guard !session.outputs.isEmpty else {
            dismiss()
            return
        }
        if !session.canSaveToPhotos {
            showShareBeforeClose = true
            return
        }
        isSavingBeforeClose = true
        var urls = session.outputs
        // A sticker result is an APNG + GIF pair of one clip: save only the GIF.
        if urls.map({ $0.pathExtension.lowercased() }) == ["png", "gif"] {
            urls = [urls[1]]
        }
        let kind = OutputKind(urls[0])
        Task {
            do {
                if kind == .video {
                    for u in urls { try await PhotoLibrarySaver.saveVideo(u) }
                } else {
                    try await PhotoLibrarySaver.saveImageFiles(urls)
                }
                session.markResultHandled()
                isSavingBeforeClose = false
                dismiss()
            } catch {
                isSavingBeforeClose = false
                saveBeforeCloseError = error.localizedDescription
            }
        }
    }
}

struct MeshBackdropView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            LinearGradient(
                colors: isDark ? [
                    Color(red: 0.07, green: 0.08, blue: 0.14),
                    Color(red: 0.11, green: 0.09, blue: 0.17),
                    Color(red: 0.13, green: 0.10, blue: 0.14)
                ] : [
                    Color(red: 0.86, green: 0.93, blue: 1.0),
                    Color(red: 0.95, green: 0.88, blue: 0.98),
                    Color(red: 0.99, green: 0.93, blue: 0.86)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.cyan.opacity(isDark ? 0.18 : 0.35))
                .frame(width: 260, height: 260)
                .blur(radius: isDark ? 75 : 60)
                .offset(x: -110, y: -220)
            Circle()
                .fill(Color.orange.opacity(isDark ? 0.16 : 0.30))
                .frame(width: 280, height: 280)
                .blur(radius: isDark ? 80 : 70)
                .offset(x: 120, y: 180)
            if isDark {
                Circle()
                    .fill(Color.purple.opacity(0.14))
                    .frame(width: 240, height: 240)
                    .blur(radius: 75)
                    .offset(x: 80, y: -80)
            }
        }
    }
}
