#!/usr/bin/env bash
# Builds the app and installs it on your iPhone. Free signing lasts 7 days; to have the Mac renew it
# by itself, run ./scripts/auto-refresh-iphone.sh on (once).
# Reinstalling over the app keeps its data. Never delete the app to "fix" an expiry.
#
# Usage:  ./scripts/install-iphone.sh [device name or UDID]
# Needs:  Config/Local.xcconfig with your DEVELOPMENT_TEAM, the iPhone connected by cable
#         or on the same Wi-Fi (paired once in Xcode), Developer Mode on.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/iphone.sh

require_team

# One install at a time: wait for a background refresh that is busy.
mkdir -p "$REFRESH_DIR"
if [[ -z "${TOD_REFRESH_LOCKED:-}" ]]; then
  TOD_REFRESH_LOCKED=1 exec /usr/bin/lockf -k "$LOCK_FILE" "$PWD/scripts/install-iphone.sh" "$@"
fi

DEVICE="${1:-$(find_iphone)}"
if [[ -z "$DEVICE" ]]; then
  echo "error: no paired iPhone found. Connect it (cable or same Wi-Fi) and try again." >&2
  exit 1
fi
echo "→ Device: $DEVICE"

# The background refresh rebuilds exactly this code, not whatever is in the project that day.
NEXT_COPY="$REFRESH_DIR/source.next"
mkdir -p "$NEXT_COPY"
rsync -a --delete --exclude .git --exclude .build --exclude .swiftpm --exclude '*.xcodeproj' --exclude /build ./ "$NEXT_COPY/"

echo "→ Building (Release)…"
build_iphone_app build/DerivedData "platform=iOS,id=$DEVICE"

echo "→ Installing ${BUNDLE_ID}…"
install_iphone_app "$APP" "$DEVICE"
rm -rf "$SOURCE_COPY" "$REFRESH_DIR/ready"
mv "$NEXT_COPY" "$SOURCE_COPY"
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "✓ Installed. It opens until $(show_date "$(cat "$EXPIRY_FILE")")."
if [[ ! -f "$HOME/Library/LaunchAgents/com.timthang.tod.iphone-refresh.plist" ]]; then
  echo "  To have this Mac renew it by itself: ./scripts/auto-refresh-iphone.sh on"
fi
