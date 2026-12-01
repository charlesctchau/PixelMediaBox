#!/usr/bin/env bash
# Usage:
#   ./build.sh                 build for iOS Simulator, boot it, install and launch
#   TEAM_ID=ABCDE12345 DEVICE_UDID=<udid> ./build.sh   build, install and launch on a real iPhone
#   NO_RUN=1 ./build.sh        build only
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE_ID="${BUNDLE_ID:-com.charleschau.pixelmediabox}"
TEAM_ID="${TEAM_ID:-}"
DEVICE_UDID="${DEVICE_UDID:-}"
WORK_DIR="${WORK_DIR:-$HOME/setup/PixelMediaBox_build}"
APP_NAME="PixelMediaBox"

command -v xcodebuild >/dev/null || { echo "xcodebuild not found. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app"; exit 1; }

rm -rf "$WORK_DIR/src"
mkdir -p "$WORK_DIR/src"
cp -R "$SCRIPT_DIR/Sources" "$WORK_DIR/src/"
[ -d "$SCRIPT_DIR/Assets.xcassets" ] && cp -R "$SCRIPT_DIR/Assets.xcassets" "$WORK_DIR/src/"

python3 "$SCRIPT_DIR/gen_proj.py" "$WORK_DIR/src" "$BUNDLE_ID"
XCODEPROJ="$WORK_DIR/src/$APP_NAME.xcodeproj"
SCHEME="$APP_NAME"
DERIVED="$WORK_DIR/DerivedData"

ARGS=(-project "$XCODEPROJ" -scheme "$SCHEME" -configuration Debug -derivedDataPath "$DERIVED" "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID")

if [ -n "$TEAM_ID" ]; then
    ARGS+=("DEVELOPMENT_TEAM=$TEAM_ID" "-allowProvisioningUpdates")
    # Build for a generic device: xcodebuild often can't see wirelessly paired phones,
    # while devicectl (used below for install) works over USB and Wi-Fi.
    ARGS+=(-destination "generic/platform=iOS")
    APP_PATH="$DERIVED/Build/Products/Debug-iphoneos/$APP_NAME.app"
else
    # Prefer an already-booted iPhone simulator, else the first available one.
    SIM_ID=$(xcrun simctl list devices booted | grep -E "iPhone" | head -n 1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
    if [ -z "$SIM_ID" ]; then
        SIM_ID=$(xcrun simctl list devices available | grep -E "iPhone" | head -n 1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
    fi
    [ -n "$SIM_ID" ] || { echo "No iPhone simulator found. Xcode > Settings > Components: install an iOS Simulator runtime."; exit 1; }
    ARGS+=(-destination "platform=iOS Simulator,id=$SIM_ID" CODE_SIGNING_ALLOWED=NO)
    APP_PATH="$DERIVED/Build/Products/Debug-iphonesimulator/$APP_NAME.app"
fi

xcodebuild "${ARGS[@]}" build
echo "BUILD_OK -> $APP_PATH"

[ "${NO_RUN:-0}" = "1" ] && exit 0

if [ -n "$TEAM_ID" ]; then
    if [ -n "$DEVICE_UDID" ]; then
        xcrun devicectl device install app --device "$DEVICE_UDID" "$APP_PATH"
        xcrun devicectl device process launch --device "$DEVICE_UDID" "$BUNDLE_ID"
    else
        echo "Built for a device but DEVICE_UDID is empty, so nothing was installed."
        echo "Find it with: xcrun devicectl list devices"
    fi
else
    xcrun simctl boot "$SIM_ID" 2>/dev/null || true
    open -a Simulator
    xcrun simctl install "$SIM_ID" "$APP_PATH"
    xcrun simctl launch "$SIM_ID" "$BUNDLE_ID"
fi
