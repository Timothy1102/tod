<p align="center">
  <img src="design/logo/app-icon-1024.png" width="128" alt="The Tod app icon">
</p>

<h1 align="center">Tod</h1>

<p align="center">
  Notes and todos for Mac and iPhone, kept as plain Markdown files in a folder you own.<br>
  Native SwiftUI, works offline, syncs through iCloud Drive without a server or an account.
</p>

<p align="center">
  <img src="docs/screenshots/today.png" width="32%" alt="Today on the iPhone: todos with priority, project, deadline and tags">
  <img src="docs/screenshots/note.png" width="32%" alt="A note with headings, a checklist, a numbered list, a quote and a link to another note">
  <img src="docs/screenshots/board.png" width="32%" alt="A project as a board with the columns To Do, In Progress and Done">
</p>

## Why

Most notes apps keep your writing in their own database. Tod keeps one readable Markdown file per note and per todo in
a normal iCloud Drive folder. The app on each device is a fast window onto that folder:

- **Your files are the truth.** The app's database is only an index and can be rebuilt from the folder at any time.
  Edit a note in another editor, a script or an AI tool, and Tod picks up the change.
- **Nothing waits for the network.** Every edit is local first; files are written and synced in the background.
- **Nothing is silently lost.** Edits made on two devices at once are merged field by field, and whatever loses a
  conflict is kept in the version history.
- **No paid services.** It needs no Apple Developer Program membership, no server and no subscription.

A todo on disk looks like this:

```markdown
---
id: 5F1A12FC-AFBF-4CA5-B5B4-41CC18ED0E31
type: todo
title: Call the bank
status: todo
priority: high
start: 2026-12-21T17:00
deadline: null
tags: [finance]
---
Ask about the transfer limit.
```

## Features

**Notes**
- A Markdown editor without visible syntax: headings, lists, checklists, quotes, code, images and files
- `[[Links]]` between notes with backlinks, daily notes, templates, nested folders and tags
- Version history, and a view mode for reading without changing anything by accident
- Locked notes, encrypted with AES-256-GCM in the folder and on the device

**Todos**
- Quick add in plain words: `Call the bank tomorrow 5pm !high #finance @Errands due fri`
- Start dates, deadlines, reminders, subtasks, comments, repeating todos, projects and areas
- List, board and calendar views, with filters you can save
- A line in a note can become a todo; checking one checks the other

**Everywhere**
- Mac: a menu bar popup, a global hotkey for quick capture, and a command palette (⌘K)
- iPhone: widgets, Control Center buttons and a share extension
- Shortcuts and Siri, Spotlight, `tod://` links and an optional mirror into Apple Reminders
- Search across everything, Markdown import and export, PDF export, and a backup copy into Google Drive

## Status

Tod is a personal project at version 0.1. All of the above is built, and the package has 384 automated tests. Much of it
has so far been checked in the simulator and with scripted runs rather than on real devices.
[docs/status.md](docs/status.md) says for every feature what was tested and what was not.

## Build it yourself

There is no download; you build it from source. You need:

- macOS 27 and [Xcode](https://developer.apple.com/xcode/) 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- For the iPhone: iOS 27, and a free Apple ID signed in to Xcode

```bash
git clone https://github.com/Timothy1102/tod.git
```

```bash
cd tod && xcodegen generate && open Tod.xcodeproj
```

Run the `Tod` scheme. Debug builds are a separate app, "Tod Dev", with their own index. They only accept a sync folder
whose name ends in "Dev", so create `iCloud Drive/Tod Dev` and pick it when the app asks.

### Install it for daily use

The release app uses a folder without the "Dev" suffix, e.g. `iCloud Drive/Tod`. Before you trust it with real notes,
go through the [two-device checklist](docs/sync-checklist.md).

On the Mac, this builds the app, replaces `/Applications/Tod.app` and opens it:

```bash
./scripts/install-mac.sh
```

For the iPhone, first copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and fill in your team ID and a
bundle ID prefix of your own. Then connect the iPhone and run:

```bash
./scripts/install-iphone.sh
```

An app signed with a free Apple ID stops opening after 7 days. This lets the Mac renew it in the background:

```bash
./scripts/auto-refresh-iphone.sh on
```

### Run the tests

```bash
cd Packages/TodKit && swift test
```

If `swift` or `xcodebuild` can't find Xcode, put `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in front of
the command, or select Xcode once with `sudo xcode-select -s /Applications/Xcode.app`.

## How it works

```
SwiftUI views ──▶ local index (SwiftData) ◀──▶ sync engine ◀──▶ folder of Markdown files ◀── iCloud Drive
```

Swift 6 with strict concurrency. Most of the code is a local package, and its core has no I/O:

| Folder | What is in it |
|---|---|
| `Packages/TodKit/…/TodCore` | Record types, front matter, merging, quick-add parser, recurrence, encryption of locked notes |
| `Packages/TodKit/…/TodSync` | Coordinated folder access and the sync engine |
| `Packages/TodKit/…/TodData` | The SwiftData index, search, version history, links between notes and todos |
| `Packages/TodKit/…/TodEditor` | The note editor, built on TextKit 2 |
| `Packages/TodKit/…/TodServices` | Notifications, Reminders, Spotlight, backup, PDF, keychain |
| `Packages/TodKit/…/TodShared` | What the app shares with its extensions |
| `App/` | The app: `Shared`, `macOS` and `iOS` |
| `Extensions/` | iPhone widgets and the share extension |
| `design/logo/` | The icon and its drawings |

`Tod.xcodeproj` is generated from [project.yml](project.yml) and not committed.

More to read:

- [PLAN.md](PLAN.md): the product and technical plan, with the file formats (section 6) and sync design (section 7)
- [docs/status.md](docs/status.md): the state of every feature, and performance figures
- [docs/layout.md](docs/layout.md): what is in every folder
- [docs/ux-audit.md](docs/ux-audit.md): a UX review of the app, and what was fixed
- [CLAUDE.md](CLAUDE.md): architecture notes and the rules that are easy to break

Built with [Yams](https://github.com/jpsim/Yams) and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts).

## License

[MIT](LICENSE) © Tim Vu
