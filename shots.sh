#!/bin/bash
# Capture App Store screenshots from the iPhone 17 Pro Max and iPad Pro 13-inch simulators.
# Usage: ./shots.sh [lang ...]   (default: zh-Hant en zh-Hans ja ko)
# Output: ~/Desktop/AppStoreShots/<lang>/
#   iPhone17ProMax_*  1320x2868 (6.9-inch slot)
#   iPhone63_*        1206x2622 resized copy (6.3-inch slot)
#   iPadPro13inchM5_* 2064x2752 (13-inch iPad slot)
# For each language the simulator's system language/region is switched too (with a reboot),
# so system UI such as the iPad status bar date matches. Original settings are restored at the end.
set -e
cd "$(dirname "$0")"
BUNDLE_ID="com.charleschau.pixelmediabox"
OUT="${OUT:-$HOME/Desktop/AppStoreShots}"
APPEARANCE="${APPEARANCE:-}"
DEVICES=("iPhone 17 Pro Max" "iPad Pro 13-inch (M5)")
if [ $# -gt 0 ]; then LANGS=("$@"); else LANGS=(zh-Hant en zh-Hans ja ko); fi

# System region per language (drives the status bar date format)
region_for() {
  case "$1" in
    zh-Hant) echo zh_HK ;;
    zh-Hans) echo zh_CN ;;
    en) echo en_US ;;
    ja) echo ja_JP ;;
    ko) echo ko_KR ;;
    *) echo "${1//-/_}" ;;
  esac
}

# Start each requested language clean so old shots never mix in; other languages are left alone
for LANG_CODE in "${LANGS[@]}"; do
  rm -rf "${OUT:?}/$LANG_CODE" && mkdir -p "$OUT/$LANG_CODE"
done

python3 gen_proj.py . "$BUNDLE_ID" >/dev/null
DERIVED="$HOME/setup/PixelMediaBox_shots"
xcodebuild -project PixelMediaBox.xcodeproj -scheme PixelMediaBox -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO build -quiet
APP="$DERIVED/Build/Products/Debug-iphonesimulator/PixelMediaBox.app"

# Boot (or reboot) a simulator and re-apply the clean 9:41 status bar, which a reboot clears
boot_clean() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl status_bar "$1" override --time "9:41" --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4
}

# Set the simulator's system language and region, then reboot so SpringBoard picks them up
set_system_language() { # $1 udid, $2 language array (plist syntax), $3 locale
  xcrun simctl spawn "$1" defaults write -g AppleLanguages "$2"
  xcrun simctl spawn "$1" defaults write -g AppleLocale -string "$3"
  xcrun simctl shutdown "$1" 2>/dev/null || true
  boot_clean "$1"
}

for NAME in "${DEVICES[@]}"; do
  UDID=$(xcrun simctl list devices available | grep -F "$NAME (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$UDID" ] && { echo "Simulator not found: $NAME"; continue; }
  TAG=$(echo "$NAME" | tr -cd '[:alnum:]')
  boot_clean "$UDID"
  xcrun simctl install "$UDID" "$APP"

  # Remember the original system settings so they can be put back afterwards
  ORIG_LANGS=$(xcrun simctl spawn "$UDID" defaults read -g AppleLanguages 2>/dev/null | tr -d '\n' || true)
  ORIG_LOCALE=$(xcrun simctl spawn "$UDID" defaults read -g AppleLocale 2>/dev/null || true)

  if [ -n "$APPEARANCE" ]; then
    xcrun simctl ui "$UDID" appearance "$APPEARANCE" 2>/dev/null || true
  fi

  for LANG_CODE in "${LANGS[@]}"; do
    set_system_language "$UDID" "($LANG_CODE)" "$(region_for "$LANG_CODE")"
    if [ -n "$APPEARANCE" ]; then
      xcrun simctl ui "$UDID" appearance "$APPEARANCE" 2>/dev/null || true
    fi

    shoot() { # $1 file suffix, rest = extra launch args
      local suffix="$1"; shift
      local file="$OUT/$LANG_CODE/${TAG}_${suffix}.png"
      local extra=()
      if [ -n "$APPEARANCE" ]; then
        extra+=(-PMB_APPEARANCE "$APPEARANCE")
      fi
      xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
      xcrun simctl launch "$UDID" "$BUNDLE_ID" \
        -AppleLanguages "($LANG_CODE)" -AppleLocale "$LANG_CODE" "${extra[@]}" "$@" >/dev/null
      sleep 5
      xcrun simctl io "$UDID" screenshot "$file" >/dev/null
      echo "saved $file"
      # 6.3-inch slot: same aspect ratio as 6.9-inch, so a plain resize is enough
      if [[ "$NAME" == iPhone* ]]; then
        local small="$OUT/$LANG_CODE/iPhone63_${suffix}.png"
        sips -z 2622 1206 "$file" --out "$small" >/dev/null
        echo "saved $small"
      fi
    }
    shoot 1_home
    shoot 2_speed -PMB_OPEN_TOOL speed
    shoot 3_cropRotate -PMB_OPEN_TOOL cropRotate
    shoot 4_about -PMB_OPEN_ABOUT YES
    if [ "${INCLUDE_SETTINGS:-0}" = "1" ]; then
      shoot 5_settings -PMB_OPEN_SETTINGS YES
    fi
  done

  if [ -n "$APPEARANCE" ]; then
    xcrun simctl ui "$UDID" appearance light 2>/dev/null || true
  fi

  if [ -n "$ORIG_LANGS" ] && [ -n "$ORIG_LOCALE" ]; then
    set_system_language "$UDID" "$ORIG_LANGS" "$ORIG_LOCALE"
    echo "restored $NAME system language: $ORIG_LANGS $ORIG_LOCALE"
  fi
done
echo "SHOTS_OK -> $OUT (${LANGS[*]})"
