# Shared by install-iphone.sh and auto-refresh-iphone.sh: build, sign and install the Release iPhone app.
# Source it from the project root, with `set -euo pipefail`.

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Everything the background refresh needs lives here, outside the project: macOS keeps background
# jobs out of ~/Desktop and ~/Documents, and half-finished edits must never reach the phone.
REFRESH_DIR="$HOME/Library/Application Support/Tod iPhone Refresh"
SOURCE_COPY="$REFRESH_DIR/source"       # the code of the last build you installed yourself
DEVICE_FILE="$REFRESH_DIR/device"       # UDID of the iPhone it went to
EXPIRY_FILE="$REFRESH_DIR/expires"      # when the app on the iPhone stops opening (seconds since 1970)
LOCK_FILE="$REFRESH_DIR/lock"

PROFILES_DIR="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"

require_team() {
  if [[ ! -f Config/Local.xcconfig ]] || ! grep -Eq '^DEVELOPMENT_TEAM *= *[A-Z0-9]{10}' Config/Local.xcconfig; then
    echo "error: set DEVELOPMENT_TEAM in Config/Local.xcconfig first (see Config/Local.example.xcconfig)." >&2
    return 1
  fi
}

# The UDID of the first paired iPhone, or nothing.
find_iphone() {
  local json
  json="$(mktemp)"
  xcrun devicectl list devices --timeout 30 --json-output "$json" >/dev/null 2>&1 || true
  /usr/bin/python3 - "$json" <<'PY'
import json, sys
try:
    devices = json.load(open(sys.argv[1])).get("result", {}).get("devices", [])
except ValueError:
    devices = []
for d in devices:
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") == "iOS" and hw.get("reality") == "physical" and hw.get("udid"):
        print(hw["udid"]); break
PY
  rm -f "$json"
}

# profile_value <profile> <key path>
profile_value() {
  security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw -o - - 2>/dev/null
}

# The earliest expiry in a built app (the app and its extensions each have a profile), in seconds since 1970.
app_expiry() {
  local profile date seconds earliest=""
  while IFS= read -r profile; do
    date="$(profile_value "$profile" ExpirationDate)" || return 1
    seconds="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$date" +%s)" || return 1
    if [[ -z "$earliest" || "$seconds" -lt "$earliest" ]]; then earliest="$seconds"; fi
  done < <(find "$1" -name embedded.mobileprovision)
  [[ -n "$earliest" ]] && echo "$earliest"
}

# Moves this app's cached 7-day profiles to <dir>. Xcode reuses a cached profile until its last day,
# so without this a rebuild can come out with only hours left.
set_profiles_aside() {
  local profile name
  for profile in "$PROFILES_DIR"/*.mobileprovision; do
    [[ -f "$profile" ]] || continue
    [[ "$(profile_value "$profile" TimeToLive)" == 7 ]] || continue
    name="$(profile_value "$profile" Name)"
    case "$name" in
      *": $BUNDLE_ID" | *": $BUNDLE_ID.widgets" | *": $BUNDLE_ID.share") mv "$profile" "$1/" ;;
    esac
  done
}

# build_iphone_app <derived data path> <destination>. Builds the project in the current folder with a
# fresh signature, and sets APP to the result.
build_iphone_app() {
  local derived="$1" destination="$2" aside prefix
  prefix="$(sed -nE 's/^BUNDLE_ID_PREFIX *= *([^ ]+).*/\1/p' Config/Base.xcconfig Config/Local.xcconfig | tail -1)"
  BUNDLE_ID="$prefix.notebook"
  APP="$derived/Build/Products/Release-iphoneos/Tod.app"

  xcodegen generate --quiet || return 1

  aside="$(mktemp -d)"
  set_profiles_aside "$aside"
  if ! xcodebuild \
    -project TheNotebook.xcodeproj \
    -scheme TheNotebook \
    -configuration Release \
    -destination "$destination" \
    -derivedDataPath "$derived" \
    -allowProvisioningUpdates \
    -quiet \
    build
  then
    # Offline, or Apple wants a new sign-in: the old profiles are still good until they expire.
    find "$aside" -name '*.mobileprovision' -exec mv -n {} "$PROFILES_DIR/" \;
    rm -rf "$aside"
    return 1
  fi
  rm -rf "$aside"
}

# install_iphone_app <app> <device>. Installs over the existing app, which keeps its data.
install_iphone_app() {
  local expiry
  expiry="$(app_expiry "$1")" || { echo "error: could not read the expiry of $1" >&2; return 1; }
  xcrun devicectl device install app --timeout 300 --device "$2" "$1" || return 1
  mkdir -p "$REFRESH_DIR"
  echo "$expiry" >"$EXPIRY_FILE"
  echo "$2" >"$DEVICE_FILE"
}

show_date() { date -r "$1" '+%a %e %b, %H:%M'; }
