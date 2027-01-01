# B2nd PixelBox (code name PixelMediaBox)

Free iOS video/photo tools: 0 ads, 0 subscription, 0 tracking. Brand series: BananaTheSecond (short: B2nd).
SwiftUI, iOS 17+, universal (iPhone + iPad, portrait + landscape), no third-party dependencies. All processing is on-device (AVFoundation, ImageIO, PDFKit).

## Project generation
- The Xcode project is generated, not committed: `python3 gen_proj.py . com.charleschau.pixelmediabox`
- Re-run after adding/removing files in Sources/ or editing gen_proj.py.
- Build settings (version, build number, Info.plist keys, team JAG36BFG9V) live in gen_proj.py.
- Sources/Info.plist holds only the UILaunchScreen dict and LSApplicationQueriesSchemes (neither has an INFOPLIST_KEY_* setting); other keys are INFOPLIST_KEY_* in gen_proj.py.
- Fonts and their licenses live in Sources/Fonts. gen_proj.py bundles them and writes UIAppFonts into a generated copy of Info.plist (inside the .xcodeproj).
- Downloadable Apple fonts (StickerFonts.swift) are fetched only when the user picks one.

## Build & verify
- Simulator build: `NO_RUN=1 ./build.sh` (prints BUILD_OK on success).
- Build + launch in simulator: `./build.sh`
- Sticker encoder unit tests: `./test.sh` (`./test.sh sim` for the booted simulator)
- The sticker tool can be hidden with `FeatureFlags.stickerTool`.
- Always build after changes and fix all errors and warnings before reporting done.

## Code rules
- Code comments in English only. UI strings are Traditional Chinese.
- Every text field uses .doneSubmit() (KeyboardDismiss.swift); the tool sheet provides the keyboard Done button.
- Tools never auto-save to Photos: results go through ResultReviewCard (preview, Save, Share, Discard).
- Video tools show results in LivePreviewCard (isResult: true) at the top; StatusBannerView sits right below it.
- Busy state is reported by ActionGradientButton via BusyStateKey and shown by floatingBusyOverlay().
- External links live only in AppLinks (SupportView.swift). No donation/payment links (App Store 3.1.1).
- Keep PrivacyInfo.xcprivacy accurate when adding required-reason APIs.

## Git
- Work on a feature branch, commit with clear messages, push to origin. Do not commit .team_id or build output.
- Install on the iPhone: `./phone.sh` (UDID from .device_udid, git-ignored)
- Upload to App Store Connect: run `./release.sh` — it reads `~/.appstoreconnect/release.env` for the App Store Connect API key (no interactive keychain unlock), automatically bumps `CURRENT_PROJECT_VERSION` in `gen_proj.py` using date-based `YYYYMMDDNN` (local date; starts at `01` each day and increments `NN` for additional uploads on the same day), then regenerates, archives, and uploads. Pass `--dry-run` to stop before upload.
- App Store screenshots (simulators): `./shots.sh` -> ~/Desktop/AppStoreShots

## Layout & animation
- Tool workspaces use ToolSplitLayout: children marked .toolMediaPane() go left on wide screens (>= 700pt), controls go right.
- The sticker tool uses ToolSplitLayout(pinsMedia: true): the preview stays put and the controls scroll, so its sheet has no outer ScrollView.
- Sticker preview, thumbnails and export share StickerRenderer. Vision masks need a real device or a Mac Catalyst binary; the simulator finds none.
- iPad presents tools full screen (adaptiveToolPresentation); iPhone uses a large sheet.
- Tool icons use AnimatedPixelIcon (per-function animation). No generic bounce. SNS tiles use .squashStretch().

## Localization
- Source strings are Traditional Chinese; wrap every user-facing string in `L("...")` (`%@` placeholders, args as String).
- Add en, zh-Hans, ja and ko entries to `translations` in Sources/Localization.swift for each new string. Non-Chinese devices get English.
- Per-language app name / permission text: Sources/<lang>.lproj/InfoPlist.strings.
