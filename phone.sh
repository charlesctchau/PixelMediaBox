#!/bin/bash
# Build and install the app on a connected iPhone.
# Device UDID comes from DEVICE_UDID env var or a local .device_udid file (git-ignored).
set -e
cd "$(dirname "$0")"

UDID="${DEVICE_UDID:-}"
if [ -z "$UDID" ] && [ -f .device_udid ]; then
  UDID="$(tr -d '[:space:]' < .device_udid)"
fi
if [ -z "$UDID" ]; then
  echo "No device UDID. Run: xcrun devicectl list devices"
  echo "Then save it once:  echo YOUR_UDID > .device_udid"
  exit 1
fi

# SSH sessions start with a locked keychain, which makes codesign fail (errSecInternalComponent).
security unlock-keychain ~/Library/Keychains/login.keychain-db

python3 gen_proj.py . com.charleschau.pixelmediabox
TEAM_ID="${TEAM_ID:-JAG36BFG9V}" DEVICE_UDID="$UDID" ./build.sh
