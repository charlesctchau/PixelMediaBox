#!/bin/bash
# Archive a Release build and upload it to App Store Connect (uses the Apple ID signed in to Xcode).
# Bump CURRENT_PROJECT_VERSION in gen_proj.py before each upload.
set -e
cd "$(dirname "$0")"

TEAM_ID="${TEAM_ID:-JAG36BFG9V}"
OUT="${OUT:-$HOME/setup/PixelMediaBox_release}"
ARCHIVE="$OUT/PixelMediaBox.xcarchive"
mkdir -p "$OUT"

# SSH sessions start with a locked keychain, which makes codesign fail.
security unlock-keychain ~/Library/Keychains/login.keychain-db

python3 gen_proj.py . com.charleschau.pixelmediabox

xcodebuild -project PixelMediaBox.xcodeproj -scheme PixelMediaBox -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" \
  DEVELOPMENT_TEAM="$TEAM_ID" -allowProvisioningUpdates archive

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates

echo "UPLOAD_OK - build will appear in App Store Connect / TestFlight after processing (5-30 min)."
