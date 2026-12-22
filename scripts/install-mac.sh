#!/usr/bin/env bash
# Builds the Release app ("Tod", your real notes) and installs it in /Applications.
# A Mac build has no expiry; run this again whenever you want the latest code.
#
# The Release app keeps its own index and its own folder bookmark, separate from "Tod Dev",
# so installing it never touches your test data. Your notes live in the sync folder, not in the app:
# replacing the app keeps everything.
#
# Usage:  ./scripts/install-mac.sh
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

xcodegen generate --quiet

echo "→ Building (Release)…"
xcodebuild \
  -project TheNotebook.xcodeproj \
  -scheme TheNotebook \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  -quiet \
  build

APP="build/DerivedData/Build/Products/Release/Tod.app"
DEST="/Applications/Tod.app"
# The app was called Notebook until December 2026. Same bundle ID, so only one copy may stay.
OLD_DEST="/Applications/Notebook.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"

is_running() { pgrep -xq Tod || pgrep -xq Notebook; }
if is_running; then
  echo "→ Quitting the running app (unsynced edits stay in its index and are written on next launch)…"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do is_running || break; sleep 0.5; done
fi

echo "→ Installing to ${DEST}…"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/Tod.app"
rm -rf "$DEST"
mv "$STAGING/Tod.app" "$DEST"
if [[ -d "$OLD_DEST" && "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$OLD_DEST/Contents/Info.plist")" == "$BUNDLE_ID" ]]; then
  echo "→ Removing $OLD_DEST (the same app under its old name)…"
  rm -rf "$OLD_DEST"
fi

open "$DEST"
echo "✓ Installed. First launch: choose your real notes folder (e.g. iCloud Drive/Notebook)."
