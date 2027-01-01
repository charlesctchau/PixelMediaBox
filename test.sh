#!/usr/bin/env bash
# Unit tests for the sticker encoders. They run as a throwaway Swift package (the Xcode project has no
# test target) and decode the output with ImageIO. Pass "sim" to run on the booted iOS Simulator instead.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK_DIR:-$HOME/setup/PixelMediaBox_test}"
rm -rf "$WORK/Sources" "$WORK/Tests"
mkdir -p "$WORK/Sources/StickerCore" "$WORK/Tests/StickerCoreTests"
for f in AnimationFrames AnimatedWebPEncoder APNGEncoder StickerCompressor StickerLayout StickerOptions StickerTracking; do
  cp "$ROOT/Sources/$f.swift" "$WORK/Sources/StickerCore/"
done
cp "$ROOT"/Tests/*.swift "$WORK/Tests/StickerCoreTests/"
cat > "$WORK/Package.swift" <<'PKG'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "StickerCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "StickerCore", targets: ["StickerCore"])],
    targets: [
        .target(name: "StickerCore"),
        .testTarget(name: "StickerCoreTests", dependencies: ["StickerCore"]),
    ]
)
PKG
cd "$WORK"
if [ "${1:-}" = "sim" ]; then
  SIM_ID=$(xcrun simctl list devices booted | grep -E "iPhone" | head -n 1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/')
  xcodebuild test -scheme StickerCore -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$WORK/DerivedData"
else
  swift test -c release -Xswiftc -enable-testing
fi
