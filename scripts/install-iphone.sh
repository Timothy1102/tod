#!/usr/bin/env bash
# Rebuilds the app and installs it on your iPhone (the weekly refresh for free signing).
# Reinstalling over the app keeps its data. Never delete the app to "fix" an expiry.
#
# Usage:  ./scripts/install-iphone.sh [device name or UDID]
# Needs:  Config/Local.xcconfig with your DEVELOPMENT_TEAM, the iPhone connected by cable
#         or on the same Wi-Fi (paired once in Xcode), Developer Mode on.
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [[ ! -f Config/Local.xcconfig ]] || ! grep -Eq '^DEVELOPMENT_TEAM *= *[A-Z0-9]{10}' Config/Local.xcconfig; then
  echo "error: set DEVELOPMENT_TEAM in Config/Local.xcconfig first (see Config/Local.example.xcconfig)." >&2
  exit 1
fi

DEVICE="${1:-}"
if [[ -z "$DEVICE" ]]; then
  JSON="$(mktemp)"
  trap 'rm -f "$JSON"' EXIT
  xcrun devicectl list devices --json-output "$JSON" >/dev/null
  DEVICE="$(/usr/bin/python3 - "$JSON" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1])).get("result", {}).get("devices", [])
for d in devices:
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") == "iOS" and hw.get("reality") == "physical" and hw.get("udid"):
        print(hw["udid"]); break
PY
)"
  if [[ -z "$DEVICE" ]]; then
    echo "error: no paired iPhone found. Connect it (cable or same Wi-Fi) and try again." >&2
    exit 1
  fi
fi
echo "→ Device: $DEVICE"

xcodegen generate --quiet

echo "→ Building (Release)…"
xcodebuild \
  -project TheNotebook.xcodeproj \
  -scheme TheNotebook \
  -configuration Release \
  -destination "platform=iOS,id=$DEVICE" \
  -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates \
  -quiet \
  build

APP="build/DerivedData/Build/Products/Release-iphoneos/Notebook.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"

echo "→ Installing $BUNDLE_ID…"
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "✓ Installed. Free signing lasts 7 days; run this again next week."
