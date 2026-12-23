---
name: install-devices
description: Install or update the real Tod app on both of the user's devices, this Mac and their iPhone. Use when asked to install, reinstall, update or deploy the app "on my devices", "on both", "on my Mac and iPhone". Not for trying out a change, which uses Debug builds ("Tod Dev").
---

# Install Tod on the Mac and the iPhone

This replaces the **real** app the user keeps their notes in. Being asked to install is the go-ahead; don't ask again. Notes survive: they live in the sync folder, and reinstalling keeps the app's data.

Run everything from the repository root.

## 1. Check what will be installed

```bash
git status --short && git log -1 --oneline
```

The scripts build the working tree as it is. If there are uncommitted changes, name them and ask before putting them in the real app.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl list devices
```

The physical iPhone should be `available` or `connected` (the simulator doesn't count). If it can't be reached, still install on the Mac and say the iPhone is left.

## 2. Install, one after the other

Both scripts build into `build/DerivedData`, so never run them in parallel. Give each a 10 minute timeout. Each worked only if its output has `✓ Installed`; keep that in mind when piping through `tail`, which hides the exit status.

```bash
./scripts/install-mac.sh
```

It quits the running app, replaces `/Applications/Tod.app` and opens it. Its "First launch: choose your real notes folder" line is printed every time.

```bash
./scripts/install-iphone.sh
```

It prints the device UDID and the bundle ID, which the check below needs.

## 3. Verify

```bash
pgrep -lx Tod
```

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun devicectl device info apps --device <UDID> --bundle-id <bundle ID>
```

```bash
./scripts/auto-refresh-iphone.sh status
```

## 4. Report

Say which commit is installed on which device, when the iPhone app stops opening (free signing lasts 7 days) and whether automatic renewal is on. If it is off, mention `./scripts/auto-refresh-iphone.sh on`, but don't turn it on unasked. These checks don't look at either screen, so don't claim the notes are showing.

## If the iPhone install fails

- `set DEVELOPMENT_TEAM`: `Config/Local.xcconfig` is missing it (see `Config/Local.example.xcconfig`).
- `no paired iPhone found`: the user connects it by cable or joins the same Wi-Fi. Developer Mode must be on.
- Signing or account errors: the user signs in again under Xcode → Settings → Apple Accounts.
- **Never delete the app from the iPhone** to fix an install or an expiry: that loses its data.
