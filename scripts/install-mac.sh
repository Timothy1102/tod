#!/usr/bin/env bash
# Builds the Release app ("Notebook", your real notebook) and installs it in /Applications.
# A Mac build has no expiry; run this again whenever you want the latest code.
#
# The Release app keeps its own index and its own folder bookmark, separate from "Notebook Dev",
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

APP="build/DerivedData/Build/Products/Release/Notebook.app"
DEST="/Applications/Notebook.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"

if pgrep -xq Notebook; then
  echo "→ Quitting the running Notebook (unsynced edits stay in its index and are written on next launch)…"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -xq Notebook || break; sleep 0.5; done
fi

echo "→ Installing to $DEST…"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/Notebook.app"
rm -rf "$DEST"
mv "$STAGING/Notebook.app" "$DEST"

open "$DEST"
echo "✓ Installed. First launch: choose your real notebook folder (e.g. iCloud Drive/Notebook)."
