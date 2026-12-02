#!/bin/bash
# Capture App Store screenshots from the iPhone 17 Pro Max and iPad Pro 13-inch simulators.
# Usage: ./shots.sh            (output: ~/Desktop/AppStoreShots)
set -e
cd "$(dirname "$0")"
BUNDLE_ID="com.charleschau.pixelmediabox"
OUT="${OUT:-$HOME/Desktop/AppStoreShots}"
DEVICES=("iPhone 17 Pro Max" "iPad Pro 13-inch (M5)")
rm -rf "$OUT" && mkdir -p "$OUT"   # start clean so old shots never mix in

python3 gen_proj.py . "$BUNDLE_ID" >/dev/null
DERIVED="$HOME/setup/PixelMediaBox_shots"
xcodebuild -project PixelMediaBox.xcodeproj -scheme PixelMediaBox -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO build -quiet
APP="$DERIVED/Build/Products/Debug-iphonesimulator/PixelMediaBox.app"

for NAME in "${DEVICES[@]}"; do
  UDID=$(xcrun simctl list devices available | grep -F "$NAME (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$UDID" ] && { echo "Simulator not found: $NAME"; continue; }
  TAG=$(echo "$NAME" | tr -cd '[:alnum:]')
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4
  xcrun simctl install "$UDID" "$APP"

  shoot() { # $1 file suffix, rest = launch args
    local suffix="$1"; shift
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
    xcrun simctl launch "$UDID" "$BUNDLE_ID" "$@" >/dev/null
    sleep 5
    xcrun simctl io "$UDID" screenshot "$OUT/${TAG}_${suffix}.png" >/dev/null
    echo "saved $OUT/${TAG}_${suffix}.png"
  }
  shoot 1_home
  shoot 2_speed -PMB_OPEN_TOOL speed
  shoot 3_cropRotate -PMB_OPEN_TOOL cropRotate
  shoot 4_about -PMB_OPEN_ABOUT YES
done
echo "SHOTS_OK -> $OUT"
