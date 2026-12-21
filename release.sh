#!/bin/bash
# Archive a Release build and upload it to App Store Connect using an App Store Connect API key.
# Reads credentials from ~/.appstoreconnect/release.env (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH).
# Automatically bumps CURRENT_PROJECT_VERSION in gen_proj.py using date-based YYYYMMDDNN.
# Pass --dry-run (or DRY_RUN=1) to stop before uploading.
set -e
cd "$(dirname "$0")"

DRY_RUN="${DRY_RUN:-0}"
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

ENV_FILE="${RELEASE_ENV:-$HOME/.appstoreconnect/release.env}"
if [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
fi

TEAM_ID="${TEAM_ID:-JAG36BFG9V}"
OUT="${OUT:-$HOME/setup/PixelMediaBox_release}"
ARCHIVE="$OUT/PixelMediaBox.xcarchive"
mkdir -p "$OUT"

AUTH_ARGS=()
if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
  AUTH_ARGS=(
    -authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
  )
elif [ "$DRY_RUN" != "1" ]; then
  echo "Error: ASC_KEY_PATH, ASC_KEY_ID, and ASC_ISSUER_ID must be set (e.g. in $ENV_FILE)." >&2
  exit 1
fi

# Bump CURRENT_PROJECT_VERSION in gen_proj.py to today's local date YYYYMMDDNN.
NEW_BUILD=$(python3 - <<'PY'
import datetime, re

path = "gen_proj.py"
with open(path, encoding="utf-8") as f:
    text = f.read()

today = datetime.date.today().strftime("%Y%m%d")
m = re.search(r"CURRENT_PROJECT_VERSION\s*=\s*(\d+)", text)
if not m:
    raise SystemExit("CURRENT_PROJECT_VERSION not found in gen_proj.py")

current = m.group(1)
if len(current) == 10 and current.startswith(today):
    next_build = f"{today}{int(current[8:]) + 1:02d}"
else:
    next_build = f"{today}01"

updated, count = re.subn(
    r"(CURRENT_PROJECT_VERSION\s*=\s*)\d+",
    rf"\g<1>{next_build}",
    text,
)
if count == 0:
    raise SystemExit("Failed to update CURRENT_PROJECT_VERSION in gen_proj.py")

with open(path, "w", encoding="utf-8") as f:
    f.write(updated)

print(next_build)
PY
)
echo "Build number -> $NEW_BUILD"

python3 gen_proj.py . com.charleschau.pixelmediabox

xcodebuild -project PixelMediaBox.xcodeproj -scheme PixelMediaBox -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" \
  DEVELOPMENT_TEAM="$TEAM_ID" -allowProvisioningUpdates ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} archive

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

if [ "$DRY_RUN" = "1" ]; then
  echo "DRY_RUN_OK - archive and ExportOptions.plist ready at $OUT (skipping upload)."
  exit 0
fi

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"}

echo "UPLOAD_OK - build will appear in App Store Connect / TestFlight after processing (5-30 min)."
