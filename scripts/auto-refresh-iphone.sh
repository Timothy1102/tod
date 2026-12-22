#!/usr/bin/env bash
# Renews the iPhone app before its free 7-day signature runs out, without you doing anything.
#
# Usage:  ./scripts/auto-refresh-iphone.sh on       start renewing in the background (survives restarts)
#         ./scripts/auto-refresh-iphone.sh off      stop
#         ./scripts/auto-refresh-iphone.sh status   when the app expires, and what happened last
#         ./scripts/auto-refresh-iphone.sh now      renew right away, in the background
#
# How:    launchd runs the "check" command every 15 minutes while the Mac is awake. With 3 days or less
#         left, it rebuilds the code you last installed with install-iphone.sh, freshly signed, then
#         installs it as soon as the iPhone is reachable (same Wi-Fi or cable). If that hasn't worked
#         with 36 hours left, it shows a notification, at most twice a day.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib/iphone.sh

LABEL="com.timthang.tod.iphone-refresh"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Tod iPhone Refresh.log"
READY_APP="$REFRESH_DIR/ready/Tod.app"      # built and signed, waiting for the iPhone
NOW_FLAG="$REFRESH_DIR/renew-now"
WARNED_FILE="$REFRESH_DIR/warned"
BUILD_FAILED_FILE="$REFRESH_DIR/build-failed"

HOUR=3600
RENEW_BELOW=$((72 * HOUR))
WARN_BELOW=$((36 * HOUR))
READY_MIN=$((96 * HOUR))                    # a waiting build with less than this left is built again

now() { date +%s; }
log() { echo "$(date '+%Y-%m-%d %H:%M:%S')  $*"; }
notify() {
  osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "Tod on your iPhone"' -e 'end run' "$1" >/dev/null 2>&1 || true
}

# age <file>: seconds since it was changed; huge if it doesn't exist.
age() { if [[ -f "$1" ]]; then echo $(($(now) - $(stat -f %m "$1"))); else echo 999999999; fi; }

warn_if_close() {
  local left=$(($(cat "$EXPIRY_FILE") - $(now)))
  ((left < WARN_BELOW)) || return 0
  (($(age "$WARNED_FILE") > 12 * HOUR)) || return 0
  touch "$WARNED_FILE"
  if ((left > 0)); then
    notify "Stops opening $(show_date "$(cat "$EXPIRY_FILE")"). $1"
  else
    notify "The app has expired; your notes are safe. $1"
  fi
}

check() {
  local expires left ready_left device output
  expires="$(cat "$EXPIRY_FILE")"
  left=$((expires - $(now)))
  if ((left > RENEW_BELOW)) && [[ ! -f "$NOW_FLAG" ]]; then return 0; fi
  device="$(cat "$DEVICE_FILE")"

  # 1. A freshly signed build. This doesn't need the iPhone, so it is ready when the iPhone shows up.
  ready_left=0
  if [[ -d "$READY_APP" ]]; then ready_left=$(($(app_expiry "$READY_APP" || echo 0) - $(now))); fi
  if ((ready_left < READY_MIN)); then
    # After a failed build, wait 2 hours rather than keeping the Mac busy.
    if (($(age "$BUILD_FAILED_FILE") < 2 * HOUR)) && [[ ! -f "$NOW_FLAG" ]]; then return 0; fi
    log "Building (the app on the iPhone expires $(show_date "$expires"))"
    rm -rf "$REFRESH_DIR/ready" "$REFRESH_DIR/DerivedData"
    if ! build_iphone_app "$REFRESH_DIR/DerivedData" "generic/platform=iOS"; then
      log "Build failed"
      touch "$BUILD_FAILED_FILE"
      rm -rf "$REFRESH_DIR/DerivedData" "$NOW_FLAG"
      warn_if_close "The Mac could not rebuild it: check your account in Xcode → Settings → Apple Accounts, then run scripts/install-iphone.sh."
      return 0
    fi
    mkdir -p "$REFRESH_DIR/ready"
    mv "$APP" "$READY_APP"
    rm -rf "$REFRESH_DIR/DerivedData" "$BUILD_FAILED_FILE"
    log "Built; this one lasts until $(show_date "$(app_expiry "$READY_APP")")"
  fi

  # 2. Onto the iPhone, if it is around. Otherwise the next check tries again.
  if output="$(install_iphone_app "$READY_APP" "$device" 2>&1)"; then
    rm -rf "$REFRESH_DIR/ready" "$NOW_FLAG" "$WARNED_FILE"
    log "Renewed on the iPhone until $(show_date "$(cat "$EXPIRY_FILE")")"
  else
    log "iPhone not ready, trying again later: $(grep -m1 -i error <<<"$output" || tail -1 <<<"$output")"
    warn_if_close "Unlock the iPhone near this Mac, on the same Wi-Fi or by cable, to renew it."
  fi
}

on() {
  if [[ ! -f "$EXPIRY_FILE" || ! -d "$SOURCE_COPY" ]]; then
    echo "error: install the app once with ./scripts/install-iphone.sh first." >&2
    exit 1
  fi
  # The background job runs its own copy of these scripts (see REFRESH_DIR in lib/iphone.sh).
  if [[ "$PWD" != "$SOURCE_COPY" ]]; then rsync -a --delete scripts/ "$SOURCE_COPY/scripts/"; fi
  mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
  cat >"$PLIST" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>/bin/bash</string>
		<string>$SOURCE_COPY/scripts/auto-refresh-iphone.sh</string>
		<string>check</string>
	</array>
	<key>EnvironmentVariables</key>
	<dict>
		<key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
	</dict>
	<key>RunAtLoad</key><true/>
	<key>StartInterval</key><integer>900</integer>
	<key>Nice</key><integer>10</integer>
	<key>StandardOutPath</key><string>$LOG</string>
	<key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
XML
  plutil -lint -s "$PLIST"
  launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
  # bootout returns before the old job is gone.
  for _ in {1..20}; do is_on || break; sleep 0.5; done
  launchctl bootstrap "gui/$UID" "$PLIST"
  notify "Automatic renewal is on. Problems will show up here."
  echo "✓ On. The Mac renews the iPhone app by itself from 3 days before it expires."
  status
}

off() {
  launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  echo "✓ Off. Renew by hand with ./scripts/install-iphone.sh."
}

is_on() { launchctl print "gui/$UID/$LABEL" >/dev/null 2>&1; }

status() {
  if is_on; then echo "Automatic renewal: on"; else echo "Automatic renewal: off"; fi
  if [[ -f "$EXPIRY_FILE" ]]; then
    echo "App on the iPhone opens until: $(show_date "$(cat "$EXPIRY_FILE")")"
    echo "Next renewal from: $(show_date $(($(cat "$EXPIRY_FILE") - RENEW_BELOW)))"
  fi
  if [[ -d "$READY_APP" ]]; then echo "A renewed build is waiting for the iPhone."; fi
  if [[ -s "$LOG" ]]; then echo "Last lines of $LOG:"; tail -5 "$LOG" | sed 's/^/  /'; fi
}

case "${1:-status}" in
  on) on ;;
  off) off ;;
  status) status ;;
  now)
    is_on || { echo "error: turn it on first: ./scripts/auto-refresh-iphone.sh on" >&2; exit 1; }
    touch "$NOW_FLAG"
    launchctl kickstart "gui/$UID/$LABEL"
    echo "→ Renewing in the background; this takes a few minutes. See: ./scripts/auto-refresh-iphone.sh status"
    ;;
  check)
    # One at a time, also with install-iphone.sh; and no idle sleep halfway through.
    if [[ -z "${TOD_REFRESH_LOCKED:-}" ]]; then
      export TOD_REFRESH_LOCKED=1
      exec /usr/bin/lockf -s -k -t 0 "$LOCK_FILE" /usr/bin/caffeinate -i /bin/bash "$PWD/scripts/auto-refresh-iphone.sh" check
    fi
    check
    ;;
  *) echo "usage: $0 on | off | status | now" >&2; exit 2 ;;
esac
