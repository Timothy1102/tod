# The Notebook — Product & Technical Plan

> Working title: **The Notebook**. A personal notes + todo app for macOS and iOS, synced through a folder in iCloud Drive.
> Status: planning draft, written 2026-12-21, revised the same day for the **zero-cost constraint**.
> Phases 1–10 and 13 are built (state and open checks in [README.md](README.md)). What comes next is in **section 15**, added 2026-12-22.

## How to use this document

- Section 0 states the zero-cost constraint and what it changes.
- Sections 1–4 describe **what** to build (features and UX).
- Sections 5–9 describe **how** (architecture, data and file formats, sync, editor, AI-readiness).
- Section 10 is the **roadmap**: phases sized so each one fits one or two implementation sessions and ends in something you can run.
- Section 11 lists **prerequisites** you must do yourself before Phase 0.
- Section 12 lists the **decisions I made on your behalf** that you should confirm or overrule.
- Section 15 plans the **"Later" phases (11–19)**, written after phases 1–10 were built.

---

## 0. The zero-cost constraint

**Rule: no paid Apple Developer Program, no paid services, no paid third-party products.** Free tools and open-source libraries are allowed (Xcode, XcodeGen, open-source Swift packages). I am assuming you already have an Apple ID with the free 5 GB of iCloud storage, since both of your devices use it.

What a free Apple ID ("Personal Team") cannot do, and what the plan does instead:

| Not available for free | Consequence | What the plan does instead |
|---|---|---|
| CloudKit, iCloud containers, iCloud key-value store | No "automatic" database sync | **Sync through plain files in a folder you pick in iCloud Drive.** No entitlement needed; iCloud Drive moves the files (section 7). |
| Push notifications | A device is not woken when the other one changes something | The app syncs when it is open, when it returns to the foreground, and opportunistically in the background. Reminders can optionally be mirrored into Apple Reminders so they fire everywhere (9.2). |
| iPhone builds that last | **An iPhone app signed with a free Apple ID stops launching after 7 days** | The Mac rebuilds and reinstalls it by itself before that (`auto-refresh-iphone.sh`); reinstalling over the app keeps its data (section 11). |
| TestFlight / App Store | No over-the-air install | Install from the Mac by cable or Wi-Fi. |
| More than 10 App IDs / 3 devices | Each extension (widget, share extension) uses one App ID | Fine: app + widget + share extension = 3. |

The Mac side is unaffected: a locally built Mac app has no expiry and needs no account features.

A side effect worth having: because the data now lives as **readable Markdown files in a folder you own**, export and AI integration stop being features to build and become properties of the design. Any tool — including Claude Code — can read and edit your notes directly.

If you ever pay for the Developer Program (required anyway to publish on the App Store), nothing here has to be thrown away; the file format stays the contract and the 7-day limit simply disappears.

---

## 1. Vision and principles

One app that holds everything you write down and everything you need to do, and that feels instant on both Mac and iPhone.

| Principle | What it means in practice |
|---|---|
| **Local-first** | Every tap and keystroke reads and writes an on-device database. The network is never in the interaction path. Files are written and synced in the background. The app works fully offline. |
| **Native** | Swift + SwiftUI, platform conventions on each device. No web views, no cross-platform runtime. This is the main lever for "smoothest UX". |
| **Capture in under 2 seconds** | From anywhere (menu bar, global hotkey, widget, lock screen, share sheet) you can file a thought or a todo without opening the main window. |
| **Notes and todos are linked, not separate apps** | A checklist line in a note can become a real todo. A todo can point back to the note it came from. A daily note shows today's todos. |
| **Your data is plain files you own** | One Markdown file per note and per todo, in your own cloud folder. No proprietary database is ever the only copy. |
| **AI-ready, not AI-dependent** | Stable IDs and readable files mean AI features can be added later without a migration. Nothing in v1 requires an AI service. |
| **Free** | See section 0. |

---

## 2. Decisions at a glance

| Area | Decision | Why |
|---|---|---|
| Language / UI | Swift 6, SwiftUI (AppKit/UIKit only where SwiftUI falls short: the text editor, the quick-capture panel) | Best performance and feel on Apple platforms; one codebase for Mac + iPhone (+ iPad almost free). |
| Minimum OS | iOS 27 / macOS 27 | Personal app, so no reason to support old systems. Assumes your iPhone runs iOS 27. |
| Source of truth | **Plain files in a sync folder** (Markdown + YAML front matter, one file per record) | Free sync, free export, directly usable by other tools. |
| Sync | **iCloud Drive moves the folder**; the app reads and writes it with coordinated file access | The only free option that works on both Mac and iPhone without writing network code. |
| Local database | **SwiftData**, used as a fast index + outbox that can be rebuilt from the files at any time | First-party, no cost. Because it is a rebuildable cache, schema changes are trivial. |
| Google Drive | **Automatic mirror/backup from the Mac**, not the iPhone sync path | On iPhone, the Files picker generally cannot open a Google Drive *folder* for an app (long-standing limitation of third-party providers). iCloud Drive can. |
| Note format | WYSIWYG editor over a block model; **stored as Markdown** | You never see raw syntax while editing, but the file on disk is ordinary Markdown. |
| Editor | **Custom native editor on TextKit 2** (wrapped `UITextView` / `NSTextView`) | SwiftUI's built-in rich `TextEditor` handles bold/italic/alignment but, as of iOS 26, not attachments, and I found no evidence of list support. Re-check in the Phase 0 spike. |
| Menu bar | `NSStatusItem` + resizable `NSPanel` hosting SwiftUI + global hotkey + floating quick-capture panel | Native, small amount of code. |
| Project setup | **XcodeGen** (`project.yml`) + local Swift packages | The Xcode project is generated from a text file, so it can be created and changed from the command line. Most logic lives in packages that build and test with plain `swift test`. |
| Dependencies | As few as possible, all open source: `KeyboardShortcuts` (global hotkey), `swift-markdown` (Markdown parsing), `Yams` (YAML front matter) | Fewer moving parts, zero cost. |
| Signing / install | Free Apple ID. Mac: build and run locally. iPhone: install from the Mac, which then renews it weekly by itself | Section 0. |

---

## 3. Features

Legend: **MVP** = needed before you can use it daily. **v1** = soon after. **Later** = backlog.

### 3.1 Notes

| Feature | Stage |
|---|---|
| Create, edit, delete, duplicate notes; autosave (no save button, ever) | MVP |
| Rich text: bold, italic, underline, strikethrough, inline code, highlight, links | MVP |
| Blocks: headings (H1–H3), bullet list, numbered list, **checklist**, quote, code block, divider; indent/outdent | MVP |
| Markdown-style input shortcuts (`# `, `- `, `[] `, `> `, `**bold**`, `` ` ``) that convert as you type — you never see raw syntax | MVP |
| Folders (nestable), pin, archive, trash with 30-day recovery | MVP |
| Tags (shared with todos) | MVP |
| Note list with title, preview snippet, date; sort by edited / created / title | MVP |
| Images and file attachments inline (paste, drag-drop, photo picker, camera) | v1 |
| `[[wiki links]]` between notes with autocomplete + backlinks panel | v1 |
| Daily note (one per day, auto-created, shows that day's todos) | v1 |
| Version history (periodic local snapshots, restore any) | v1 |
| Templates (meeting notes, weekly review, …) | v1 |
| Open a note in its own window (Mac); focus / typewriter mode | v1 |
| Tables; slash-command menu (`/`) for inserting blocks | Later |
| Document scanner + OCR (VisionKit), handwriting (PencilKit, iPad) | Later |
| Lock individual notes with one password for all of them (built, see Phase 19) | v1 |
| View mode: read a note without changing it by accident; edit mode is the default (built) | v1 |

### 3.2 Todos

| Feature | Stage |
|---|---|
| Fields: title, rich notes, **status** (todo / in progress / done / cancelled), **priority** (none / low / medium / high), **start date** ("when I plan to do it"), **deadline** ("when it's due"), optional time on each, tags, project | MVP |
| **Reminders**: one or more per todo, absolute ("Tue 09:00") or relative ("1 day before deadline") | MVP |
| Smart lists: **Inbox**, **Today**, **Upcoming**, **Anytime**, **Someday**, **Logbook** (completed) | MVP |
| Projects (a list of todos with its own notes, deadline, progress ring) | MVP |
| Subtasks (simple checklist inside a todo) | MVP |
| Comments: dated remarks on a todo or subtask, with edit and delete | Built |
| Images in the notes and comments of a todo | Built |
| Manual drag-to-reorder; overdue highlighting; swipe actions (complete, schedule, delete) | MVP |
| **Natural-language quick add**: `Call the bank tomorrow 5pm !high #finance` → parsed into fields, with live preview chips | MVP |
| Recurring todos (daily / weekly on chosen days / monthly / yearly / "N days after completion") | v1 |
| Convert a checklist line in a note into a todo (stays linked both ways) | v1 |
| Mirror reminders into Apple Reminders so alerts fire on every device (9.2) | v1 |
| Filters and saved views (by tag, priority, project, date range) | v1 |
| Areas (group projects: Work, Personal, …) | v1 |
| Kanban board by status, calendar view with drag-to-reschedule | Built (Phase 13) |
| Show calendar events next to todos in Today (EventKit, read-only) | Later |
| Time estimates and a "plan my day" view | Later |

### 3.3 Capture — the part that makes it a daily habit

| Feature | Stage |
|---|---|
| **Mac menu bar popup**: quick-add field, all todos (list or board) and all notes with their details, resizable, open main window | MVP |
| **Global hotkey** (configurable) → floating Spotlight-style quick-capture panel over any app | MVP |
| iPhone: prominent "+" that opens quick add with the keyboard already up | MVP |
| Home Screen and Lock Screen widgets (Today list, quick add, pinned note) | v1 |
| Share extension: send text / URLs / images from any app into a note or the Inbox | v1 |
| App Intents: Shortcuts actions, Siri, Action Button, Control Center control ("New todo", "New note", "Append to daily note") | v1 |
| Launch at login; option to hide the Dock icon and live only in the menu bar | v1 |

Widgets and the share extension need an App Group to share data with the app. Most sources say App Groups work on a free Apple ID, but a couple disagree — it is verified in Phase 0, and if it fails these two features drop to "Later".

### 3.4 Find and navigate

| Feature | Stage |
|---|---|
| Global search across notes and todos, results as you type, matches highlighted | MVP |
| **Command palette (⌘K)** on Mac: jump to any note/project, run any action | v1 |
| Spotlight indexing (find notes and todos from system search) | v1 |
| Deep links: `notebook://note/<id>`, `notebook://todo/<id>` | v1 |
| Semantic ("meaning-based") search | Later (AI) |

### 3.5 Sync, export, backup

| Feature | Stage |
|---|---|
| Sync between Mac and iPhone through an iCloud Drive folder, offline-capable, with a small sync status indicator | MVP |
| The sync folder is itself a complete, readable export at all times | MVP (by design) |
| Conflict handling: nothing is silently lost; the losing version goes to version history | MVP |
| Export a single note as Markdown / PDF / plain text (share sheet) | v1 |
| "Tidy export": a copy of everything with human-friendly file names and folder structure | v1 |
| **Automatic mirror** of the sync folder into Google Drive (or any other folder) from the Mac | v1 |
| Import a folder of plain Markdown files | v1 |
| Import from Apple Notes / Reminders | Later |

### 3.6 Future AI features (not in v1 — the design just keeps the door open)

Summarize a note · extract todos from meeting notes · auto-suggest tags and titles · semantic search · "ask my notes" chat · daily briefing ("what matters today") · smart scheduling of unscheduled todos · voice memo → structured note.

Under the zero-cost rule these run on Apple's **on-device model** (Foundation Models framework, free and private). It does not run on an iPhone 13, so these are Mac features for now (15.1; phases 17 and 18). A hosted model API costs money per use and stays out unless you decide otherwise. And because the data is a folder of Markdown, the Claude Code you already use can work with your notes and todos today, with no extra feature built.

---

## 4. UX design

### 4.1 Mac

```
┌──────────────┬───────────────────────┬──────────────────────────────────┐
│ Sidebar      │ List                  │ Detail                           │
│              │                       │                                  │
│ ▸ Inbox    3 │ ○ Call the bank  !    │  # Meeting notes                 │
│ ▸ Today    5 │ ○ Review PR           │                                  │
│ ▸ Upcoming   │ ● Draft plan     ⏰   │  Body text with **rich** styles  │
│ ▸ Anytime    │                       │  ☐ a checklist line              │
│ ──────────── │                       │  ☑ another one                   │
│ Notes        │                       │                                  │
│  ▸ All       │                       │                                  │
│  ▸ Folder A  │                       │                                  │
│ Projects     │                       │                                  │
│  ◔ Launch    │                       │                                  │
│ Tags         │                       │                                  │
└──────────────┴───────────────────────┴──────────────────────────────────┘
```

- Three-column `NavigationSplitView`; the sidebar mixes todo smart lists, note folders, projects and tags in one place.
- Keyboard-first: ⌘N new note, ⌘⇧N new todo, ⌘K palette, ⌘F search, ⌘1…⌘5 smart lists, Space to preview, ⌘↩ complete, ⌘T set date, arrow keys everywhere.
- Todos expand **inline** in the list to edit (no modal sheets on Mac).
- Menu bar popover and quick-capture panel as in 3.3. Closing the main window does not quit the app.
- Full undo/redo, drag and drop between lists/folders, multiple windows.

### 4.2 iPhone

- Tab bar: **Today** · **Notes** · **Todos** · **Search**, plus a floating **+**.
- Today is the home screen: overdue, today's todos, today's daily note, pinned notes.
- Quick add as a half-height sheet with the keyboard up and one-tap chips for date / priority / project / reminder.
- Swipe to complete / schedule / delete; long-press context menus; pull down to search.
- Formatting bar above the keyboard in the editor.
- Haptics on complete, reorder, and pin.
- First launch asks you to pick the sync folder in iCloud Drive (one time).

### 4.3 Look and feel

- Use the system design language (Liquid Glass materials, standard controls) rather than fighting it; it keeps the app feeling at home on each OS release.
- One accent colour (user-selectable), restrained palette, colour reserved for meaning: priority, overdue, tags.
- Typography: SF Pro for UI; choice of SF / New York (serif) / SF Mono for note body; adjustable text size and line width.
- Light and dark mode from day one; Dynamic Type and VoiceOver labels from day one (cheap now, expensive later).
- Motion: completing a todo gets a short, satisfying checkmark animation and a delayed fade-out (with undo); list changes animate; no animation longer than ~300 ms, none that block input.
- All user-facing strings go through a String Catalog so adding a language later is trivial.

### 4.4 Performance budgets (treat as acceptance criteria)

| Metric | Target |
|---|---|
| Cold launch to usable list | < 500 ms (from the local index; the folder scan runs afterwards in the background) |
| Hotkey → quick-capture panel visible | < 100 ms |
| Typing in a 20,000-word note | no dropped frames |
| Search across 5,000 notes | results in < 100 ms |
| Local write after any edit | immediate; file writing and sync are never awaited |
| Change on one device visible on the other, both apps open and online | typically under a minute (depends on iCloud Drive, not on the app) |

---

## 5. Architecture

### 5.1 Layout

```
the-notebook/
├── project.yml                  # XcodeGen spec → generates TheNotebook.xcodeproj (not committed)
├── scripts/install-iphone.sh    # one-command rebuild + reinstall (the weekly refresh)
├── scripts/auto-refresh-iphone.sh  # the Mac does that refresh by itself
├── App/                         # the single multiplatform app target (iPhone, iPad, Mac)
│   ├── Shared/                  # App entry, scenes, navigation, feature views
│   ├── macOS/                   # menu bar popup, quick-capture NSPanel, hotkey, launch-at-login
│   └── iOS/                     # tab bar shell, keyboard accessory, folder picker glue
├── Extensions/
│   ├── Widgets/                 # WidgetKit (v1)
│   └── ShareExtension/          # (v1)
├── Packages/NotebookKit/        # local Swift package, several library targets:
│   ├── NotebookCore             # pure Swift: record types, file formats (Markdown + front matter),
│   │                            #   block document model, merge logic, date logic, recurrence,
│   │                            #   quick-add parser
│   ├── NotebookSync             # the file store and sync engine (Foundation only)
│   ├── NotebookData             # SwiftData index, queries
│   ├── NotebookEditor           # the TextKit 2 rich text editor
│   ├── NotebookServices         # notifications, Spotlight, backup mirror, (later) AI
│   └── NotebookUI               # design tokens, reusable components
└── PLAN.md
```

Why this shape:

- **`NotebookCore` and `NotebookSync` have no UI dependency**, so the trickiest logic (file format round-trips, merging, sync, recurrence, parsing) is unit-tested with `swift test` in seconds, without a simulator.
- **One multiplatform app target** rather than separate Mac and iOS apps: shared views by default, `#if os(macOS)` only at the edges.

### 5.2 Data flow

```
        user edit                                     another device / another tool
            │                                                      │
            ▼                                                      ▼
   SwiftData index  ──(debounced, background)──▶  files in sync folder  ◀── iCloud Drive
   (instant, drives UI)                                            │
            ▲                                                      │
            └──────────── folder watcher: parse changed files ─────┘
```

- Views read with SwiftData `@Query` and write through the `ModelContext`. The UI never touches files.
- A background actor (the sync engine) writes dirty records to files and applies file changes to the index.
- The folder is the durable truth; the index additionally holds edits made in the last second or two that are not yet on disk.
- Swift 6 strict concurrency on from the start.

### 5.3 Testing

| Layer | How |
|---|---|
| `NotebookCore` | Swift Testing unit tests; round-trip tests for block model ↔ Markdown and record ↔ file |
| `NotebookSync` | **Two simulated devices sharing one temporary folder** — create/edit/delete/conflict scenarios run as ordinary unit tests. (File-based sync is far more testable than CloudKit.) |
| `NotebookData` | Tests against an in-memory `ModelContainer` |
| Editor | Unit tests on the model ↔ attributed-string mapping; manual checklist for typing feel |
| Real iCloud Drive behaviour | Manual two-device checklist (7.6) |
| UI | A few UI tests for the critical paths only |

---

## 6. Data and file formats

### 6.1 The sync folder

You create one folder in iCloud Drive (for example `iCloud Drive/Notebook`) and pick it once on each device.

```
Notebook/
├── notebook.json                # format version (1, or 2 once there are locked notes), created date
├── notes/<id>.md                # one file per note
├── todos/<id>.md                # one file per todo
├── projects/<id>.md             # one file per project (it has its own notes)
├── meta/
│   ├── folders/<id>.json
│   ├── areas/<id>.json
│   ├── filters/<id>.json        # saved filters
│   ├── sections/<id>.json       # board sections (name and order); a todo names its own with `section:`
│   ├── keys/<id>.json           # the key of locked notes, encrypted with their password
│   └── settings.json            # settings that should follow you (accent colour, note font, …)
└── attachments/<Notebook>/<Note title>/<name>-<random>.<ext>   # images and files; written once, never modified
                                 # (pictures of todos: Todos/<Project>/<Todo title>/)
                                 # (<id>.<ext>.locked if encrypted; before December 2026 all were attachments/<id>.<ext>)
```

Design rules, each one there to keep sync boring:

- **One record per file.** Two devices only touch the same file if you edit the same note or todo on both before they sync.
- **File names are stable IDs, not titles.** Renaming a note changes one line inside the file, never the file name, so there are no rename/move races. (The "tidy export" in 3.5 produces title-based names when you want them.)
- **No shared index file.** Nothing that every edit must also update.
- **Deletes are tombstones**: a `deleted:` timestamp in the file. That is also the Trash. Files are physically removed 30 days later, and with them the attachments nothing else uses.
- **Attachments are write-once**, so they can never conflict. Their path says which note they were added to, as a hint for people looking into the folder. It is not kept up to date: renaming or moving the note leaves its files where they are, because a move would rewrite the note's text and could clash with an edit on another device. A file moved by hand is still found by its unique name.
- **Tags are just names** in each record's front matter; there is no tag file to keep in sync.

### 6.2 A note file

```markdown
---
id: 7C0E4A1B-…
type: note
title: Meeting notes
created: 2026-12-21T09:14:00Z
updated: 2026-12-21T10:02:00Z
folder: 3F2A…
tags: [work, planning]
pinned: false
archived: false
---
# Meeting notes

Discussed the **launch** plan.

- [ ] Send follow-up email ^t-91b2
- [x] Book the room

![](../attachments/Work/Meeting-notes/2026-12-21-5d1e07ac.png)
```

- Body is CommonMark + task lists, with three small extensions: `==highlight==`, `<u>underline</u>`, and a trailing `^id` on a line that is linked to a todo.
- Unknown front-matter keys are preserved on save, so the format can grow and external tools can add their own fields.
- The body of a **locked note** is one sentence for people and a ` ```tod-locked ` block with the encrypted text. The front matter stays readable.

### 6.3 A todo file

```markdown
---
id: A91B…
type: todo
title: Call the bank
status: todo                 # todo | in-progress | done | cancelled
priority: high               # none | low | medium | high
start: 2026-12-22            # date only → no time-zone drift
deadline: 2026-12-24T17:00   # optional time
someday: false
project: 77AA…
parent: null                 # set for subtasks
tags: [finance]
reminders:
  - at: 2026-12-22T09:00
  - before-deadline: P1D
recurrence: null             # e.g. { every: week, on: [mon, thu] }; also interval, day, month, after: completion
order: "a3m"                 # fractional index for manual ordering
source: { note: 7C0E…, block: t-91b2 }
created: 2026-12-21T09:20:00Z
updated: 2026-12-21T09:20:00Z
completed: null
comments:                    # only when there are any
  - id: 5D20…
    created: 2026-12-21T15:02:00Z
    text: "They call back on Tuesday."
section: 3B9F…               # board section; only when it is in one
---
Ask about the transfer limit.

![](../attachments/Todos/Bank/Call-the-bank/2026-12-23-143d138a.png)
```

Details that matter:

- **IDs are UUIDs generated on the device**, stable forever, used in deep links and references.
- **Date-only values are stored as `2026-12-21`, not as an instant.** A deadline of "21 December" must not shift when you travel.
- **Comments merge one by one** (by `id`), so comments written on two offline devices are all kept. An edited one also has `edited`. The next occurrence of a repeating todo starts without comments.
- **Pictures** in the notes and in the `text` of a comment are Markdown image lines below the text, as in a note (`PicturedText`). The text is edited as plain text, so the app shows the pictures apart from it, and leaves them out of search, Spotlight and Apple Reminders. Files that were added or taken out are checked at the next launch, and deleted if nothing uses them.
- **`order` is a fractional index**, so reordering one item rewrites one file.

### 6.4 In-memory document model

The editor does not edit Markdown text. It edits a list of blocks (paragraph, heading, bullet, numbered, checklist, quote, code, divider, image, file; later table), each with inline marks (bold, italic, underline, strike, code, highlight, link, note link). `NotebookCore` converts blocks ↔ Markdown. That conversion gets exhaustive round-trip tests, and the parser is tolerant so that a file edited by hand or by another tool still opens cleanly.

### 6.5 Local index (SwiftData)

Mirrors the records above (`Note`, `Todo`, `Project`, `Folder`, `Area`, `Reminder`, `Attachment`, `NoteVersion`), plus derived and bookkeeping fields:

- `plainText`, `preview` — derived from the body on every save; power search, list snippets, Spotlight and AI.
- `isDirty`, `syncedHash`, `syncedSnapshot` — what the sync engine needs (section 7.2).

It lives in the app's own container, never in the synced folder, and can be deleted and rebuilt from the files. Since CloudKit is not involved, none of CloudKit's model restrictions apply.

---

## 7. Sync

### 7.1 How it works

- **iCloud Drive is the transport.** The app never talks to a server. It reads and writes files; the system uploads and downloads them.
- **Access without an entitlement**: you pick the folder with the standard folder picker; the app stores a bookmark and re-opens the folder on later launches. This is a documented mechanism and is exactly what a free-signed app is allowed to do.
- **All file access is coordinated** (`NSFileCoordinator`) and off the main thread, so the app and iCloud never trip over each other and the UI never waits on a download.
- **Watching for changes**: a file presenter on the folder while the app is open, a rescan whenever the app becomes active, and an opportunistic background refresh on iPhone.
- **Rescan is cheap**: compare each file's modification date and size with what the index recorded; parse only files that differ.
- **Not-yet-downloaded files** (iCloud keeps placeholders on iPhone to save space) are treated as "pending download", never as "deleted"; the engine asks for them and picks them up when they arrive.

### 7.2 Writing, reading, conflicts

- **Write path**: edit → index updated instantly, record marked dirty → after a short idle (about 1–2 s, and immediately when the app goes to the background) the engine writes the file and stores its hash and a snapshot of what was written.
- **Read path**: a file changed and its hash differs from `syncedHash` → parse → update the index.
- **Conflict** = the file changed remotely *and* the record is dirty locally, or iCloud reports conflicting versions of a file. Resolution is a **three-way merge** using `syncedSnapshot` as the common ancestor:
  - Front-matter fields merge independently: if only one side changed a field, that change wins; if both did, the later `updated` wins. So changing a deadline on the Mac and the title on the iPhone both survive.
  - The body: if only one side changed it, take that side. If both did, the newer wins and **the other is saved into the note's version history**, with a small "conflict resolved" badge. Nothing is silently discarded.
- Each device keeps version-history snapshots locally (not synced), which keeps the folder lean.

### 7.3 What this is and isn't, honestly

| | Folder sync (this plan) | CloudKit (needs paid account) |
|---|---|---|
| Cost | Free | $99/year |
| Speed, both apps open | Seconds to about a minute, at iCloud Drive's pace | Seconds |
| Device asleep / app not running | Catches up when the app next opens or gets background time | Woken by push |
| Sync code | We write it (and can unit-test it) | Automatic but opaque |
| Data format | Open files you can read | Private database |

For one person switching between a Mac and an iPhone this is a good trade. The practical habit it asks for: give the iPhone app a moment in the foreground when you pick the phone up after working on the Mac.

### 7.4 Google Drive

- **On the Mac**: the app can keep a continuously updated copy of the sync folder inside your Google Drive folder (`~/Library/CloudStorage/GoogleDrive-…/My Drive/…`), which requires the free Google Drive desktop app. That gives you a second, independent cloud copy at no cost.
- **On the iPhone**: Google Drive cannot be the sync folder, because the iOS folder picker generally does not let apps open a folder inside third-party providers such as Google Drive. To be re-checked once in Phase 0; if it turns out to work on iOS 27, Google Drive becomes a selectable sync location with no code changes.
- Talking to Google Drive's web API directly is possible and free, but it means building a network sync engine and maintaining a Google Cloud project. Not worth it while iCloud Drive does the job.

### 7.5 Development vs. real data

Debug builds use a separate index and insist on a different folder (e.g. `Notebook Dev`), so experiments can never touch your real notes. On the Mac the dev build has its own bundle ID and can sit next to the real app. The iPhone runs only the real build; iOS testing happens in the Simulator against a local folder.

### 7.6 Manual sync test checklist (run before trusting it with real data)

Create/edit/delete on A appears on B · both offline then online · same note edited on both while offline (check version history holds the loser) · different fields of one todo edited on both · large image attachment · reorder a list on both · iPhone with "Optimise Storage" evicting files · bookmark survives relaunch and the weekly reinstall · delete the local index and rebuild from the folder · edit a note file by hand in a text editor and see the app pick it up.

---

## 8. Export and AI-readiness

### 8.1 Export

The sync folder already *is* the export: Markdown + YAML + attachments, documented in section 6. On top of that:

- Single-note export as Markdown / PDF / plain text through the share sheet.
- "Tidy export": a copy with title-based file names arranged in your folder structure, for handing to someone else or another app.
- Import: any folder of Markdown files becomes notes.

### 8.2 What "AI-ready" means concretely

1. **The folder is an API.** Any tool that can read and write files can work with your notes and todos; the app picks up external edits the same way it picks up edits from your other device. Claude Code pointed at the folder can already summarise notes, create todos, or reorganise projects.
2. **Stable IDs everywhere** (records and linked lines), so a tool can reference and modify specific things.
3. **Timestamps on everything** (`created`, `updated`, `completed`) — needed for "what changed since…", summaries and briefings.
4. **Text projections in the index** (`plainText`) so in-app AI features never have to parse documents.
5. **One service boundary for in-app AI**: a small `AIProvider` protocol (`summarize`, `extractTodos`, `embed`, `chat`). First implementation: Apple's on-device model (free). A hosted-model implementation can be added later behind the same protocol if you ever choose to pay for one.
6. **App Intents expose notes and todos as entities**, which powers Shortcuts, Siri, widgets and Spotlight.
7. **Derived AI data is local and disposable**: embeddings and indexes live outside the sync folder and can be rebuilt.

---

## 9. Subsystem notes

### 9.1 Rich text editor

The editor is the highest-value component and one of the two highest-risk ones (with sync), so it gets its own package and its own phase.

- One text view per note (TextKit 2): `UITextView` on iOS, `NSTextView` on Mac, behind a shared `NotebookEditor` SwiftUI view. The platform-specific part is a thin wrapper; the mapping between the block model and the attributed string is shared.
- Each paragraph carries custom attributes (`blockKind`, `indent`, `checked`, optional link ID). Styling (fonts, spacing, list markers, checkboxes) is **derived from those attributes at render time**, never stored — so themes, text size and dark mode just work, and Mac and iPhone render the same document identically.
- Saving converts attributed string → blocks → Markdown, debounced.
- Input rules handle Markdown shortcuts, list continuation on Return, exit-list on empty Return, Tab/Shift-Tab indent.
- Staged delivery: (1) inline marks, headings, lists, checklists, quote, code, divider, links → (2) images/files, note links with autocomplete → (3) tables, slash menu.
- **Phase 0 spike**: spend an hour checking whether SwiftUI's `TextEditor` + `AttributedString` in the 27 SDK has gained lists and attachments. If it has, it could replace the wrapper and save significant work.

### 9.2 Reminders and notifications

- Local notifications (free, no entitlement) are scheduled **on each device** from that device's index. One scheduler function recomputes pending notifications whenever todos change, on launch, and after each sync pass.
- iOS allows only 64 pending local notifications per app → schedule the 64 soonest and top up on every launch.
- Notification actions: **Complete**, **Snooze 1 hour**, **Tomorrow**.
- **The limitation without push**: a reminder you create on the Mac can only fire on the iPhone after the iPhone app has synced once (opened, or given background time by iOS). Likewise a todo completed on the Mac may still alert on the iPhone if it hasn't synced.
- **Recommended fix, still free — mirror to Apple Reminders**: optionally, every todo that has a reminder is mirrored into a dedicated "Notebook" list in Apple's Reminders app (EventKit, no paid entitlement). Apple's own sync then delivers alerts on all your devices, including the Watch, whether or not this app has run. Completing it in either place updates the other. This is a v1 feature because it adds two-way bookkeeping.
- Date-only items notify at a configurable default time (e.g. 09:00).

### 9.3 Mac menu bar and quick capture

- An `NSStatusItem` opens a non-activating, resizable `NSPanel` with the SwiftUI popup (all todos and notes, list and details). Not `MenuBarExtra`: its window can't be resized.
- Global hotkey via `KeyboardShortcuts`, user-configurable in Settings.
- Quick-capture is a borderless, non-activating `NSPanel` centred on screen: type, press Return, it disappears. A prefix or toggle chooses note vs todo.
- `applicationShouldTerminateAfterLastWindowClosed` → false; `SMAppService` for launch at login; optional accessory activation policy to hide the Dock icon.
- Because the Mac app stays running in the menu bar, the Mac is effectively always in sync.

### 9.4 Search

- v1: SwiftData predicates over `title` + `plainText` for notes and `title` for todos. Fine for thousands of items.
- Core Spotlight index for system-wide search (v1).
- If it ever gets slow: a local SQLite FTS5 index as another derived store.

### 9.5 Quick-add parser

Pure Swift in `NotebookCore`, heavily unit-tested. Recognises dates (`today`, `tomorrow`, `fri`, `next week`, `21 dec`, `in 3 days`), times (`5pm`, `17:00`), `!low/!med/!high`, `#tag`, `@project`, `due <date>` for deadlines, `every <…>` for recurrence. `NSDataDetector` helps with dates; the rest is a small hand-written tokenizer. Recognised tokens show as removable chips so a misparse is one tap to fix.

---

## 10. Roadmap

Each phase ends with something runnable and a short acceptance check. Phases 0–6 together are the **MVP**: the point at which you can move your real notes and todos in.

| # | Phase | Scope | Done when |
|---|---|---|---|
| **0** | **Setup and spikes** | Install Xcode; `project.yml`; packages skeleton; git repo; free-signed build running on your iPhone; `install-iphone.sh`; **folder-sync spike** (pick an iCloud Drive folder on both devices, write on one, observe on the other; evicted files; bookmark persistence; try a Google Drive folder on iPhone); **App Group check**; **editor spike** (9.1) | A text file written by the Mac app shows up in the iPhone app and vice versa, and you know the typical delay. Editor approach confirmed. |
| **1** | **File formats and sync engine** | Record types and file formats in `NotebookCore` with round-trip tests; `NotebookSync` with the two-simulated-devices test suite, including three-way merge and tombstones; SwiftData index | `swift test` proves create/edit/delete/conflict scenarios converge. No UI yet beyond a debug list. |
| **2** | **App shell and basic CRUD** | Mac three-column shell; iPhone tab shell; folder onboarding; plain CRUD for notes (plain-text body for now), todos, folders, projects, tags; sync status indicator | You can create notes and todos on either device and see them on the other. |
| **3** | **Editor v1** | Block model ↔ Markdown with tests; TextKit 2 editor with inline marks, headings, lists, checklists, quote, code, divider, links; input rules; formatting toolbar (Mac) and keyboard bar (iPhone); autosave | Writing a long, formatted note feels as good as Apple Notes on both devices. |
| **4** | **Todos, complete, with reminders** | Status, priority, start date, deadline, subtasks; smart lists; inline editing (Mac), detail sheet (iPhone); reorder; swipe actions; quick-add parser; completion animation + undo; local notification scheduler and actions | You can run a normal working day out of it, and reminders fire. |
| **5** | **Mac menu bar and quick capture** | Menu bar popover; global hotkey; quick-capture panel; keep-alive; launch at login | Hotkey → type → Return files a todo without touching the mouse. |
| **6** | **Search, organisation, hardening** | Global search; tags UI; pin/archive/trash; conflict badge + version history viewer; empty states; the manual sync checklist (7.6); switch to the real folder | **MVP. Start using it for real.** |
| **7** | **Backup and export** | Google Drive mirror from the Mac; single-note export; tidy export; Markdown folder import | A second copy of everything exists in Google Drive and stays current. |
| **8** | **System integration** | App Intents; widgets; share extension; Spotlight; deep links; Apple Reminders mirroring | You can add a todo from the Lock Screen and from Safari's share sheet; reminders fire on every device. |
| **9** | **Editor v2 and linking** | Images/files; `[[note links]]` + backlinks; checklist line ↔ todo linking; daily note; templates | — |
| **10** | **Power features and polish** | Recurring todos; command palette; saved filters; areas; themes/typography settings; accessibility pass; performance pass against 4.4 | — |
| **11–19** | **"Later"** | Settle in · import from Apple Notes and Reminders · board and calendar views · planning the day · tables and slash menu · scanning and voice notes · AI on the Mac · search by meaning · locked notes. iPad layout, handwriting and publishing depend on your answers in 15.4. | See **section 15** |

Order rationale: the sync engine comes first because everything sits on it and it can be proven with fast tests before any UI exists. The editor is next because it carries the most remaining risk.

---

## 11. Prerequisites (you need to do these — all free)

1. **Install Xcode 27** from the Mac App Store (this Mac currently has only the Command Line Tools; it runs macOS 27.2.1, which requires Xcode 27.x). Then:
   ```bash
   sudo xcode-select -s /Applications/Xcode.app
   ```
   Open Xcode once to accept the licence and install the iOS 27 simulator runtime.
2. **Sign in to Xcode with your Apple ID** (Settings → Accounts). This creates the free "Personal Team" used for signing.
3. **iPhone on iOS 27**: enable Developer Mode (Settings → Privacy & Security), connect it to the Mac once, and trust the developer certificate when first launching the app (Settings → General → VPN & Device Management).
4. **iCloud Drive turned on** on both devices, same Apple ID.
5. Install XcodeGen:
   ```bash
   brew install xcodegen
   ```
6. Optional, for the Google Drive backup: the free Google Drive desktop app on the Mac.

**The weekly iPhone refresh.** With free signing the iPhone app stops launching 7 days after it was signed. Install it once by hand, then let the Mac renew it:

```bash
./scripts/install-iphone.sh
```

```bash
./scripts/auto-refresh-iphone.sh on
```

A background job (launchd) checks every 15 minutes while the Mac is awake. With 3 days or less left it rebuilds the code you last installed, freshly signed, and installs it once the iPhone is reachable (same Wi-Fi or cable). It works from its own copy of that code in `~/Library/Application Support/Tod iPhone Refresh`, so unfinished edits in the project never reach the phone. With 36 hours left and no success it shows a notification. `status` shows the expiry date and the last attempts. The Mac and iPhone still have to meet at least once in those last 3 days.

Your data is unaffected (it is in iCloud Drive, and reinstalling over the app keeps its local index too). Never delete the app to "fix" an expiry — just reinstall over it.

---

## 12. Decisions to confirm

I made a recommendation on each so the plan is complete; overrule any before Phase 0.

| # | Decision | My recommendation | The alternative, and when to prefer it |
|---|---|---|---|
| 1 | **Sync location** | A folder in iCloud Drive | None that is free and works on iPhone. Google Drive is the backup copy. |
| 2 | **Accepting the 7-day iPhone refresh** | Accept it; one command a week | The paid Developer Program removes it (and would also unlock CloudKit and push). That is the only thing in this plan money would improve. |
| 3 | **File names** | Stable IDs (`notes/7C0E….md`), titles inside the file | Title-based names (Obsidian-style) are nicer to browse in Finder but make renames and duplicates a sync hazard. The tidy export covers the browsing case. |
| 4 | **Note format** | WYSIWYG editing, Markdown on disk | Raw Markdown editing with syntax visible — much less editor work. Prefer it only if you actually like typing Markdown. |
| 5 | **Reminders across devices** | Local notifications in the MVP; Apple Reminders mirroring in Phase 8 | Pull the mirroring forward into Phase 4 if reminders created on the Mac must reliably alert on the iPhone from day one. |
| 6 | **Minimum OS** | iOS 27 / macOS 27 only | Lower targets only matter if you publish. |
| 7 | **iPad** | Runs, but no dedicated layout work until later | Tell me if you use an iPad daily and it moves up. (It would count as one of the 3 free devices.) |
| 8 | **App name** | **Tod** (working title was "The Notebook") | Decided December 2026. |

---

## 13. Risks

| Risk | Likelihood | Mitigation |
|---|---|---|
| iCloud Drive behaves unexpectedly with a picked folder (slow propagation, evicted files, stale bookmark) | Medium | It is the first thing tested, on real devices, in Phase 0 — before any design depends on it. All access is coordinated and off the main thread; "not downloaded" is never treated as "deleted". |
| Sync bugs lose or duplicate data | Medium | Engine is pure logic with a scenario test suite; conflicts always preserve the losing version; the folder can be put under version control or mirrored to Google Drive as a safety net; keep using your current notes app until Phase 6 passes the checklist. |
| Custom editor takes longer than planned or feels janky | Medium | Own phase; staged scope; spike first; model/mapping logic is unit-tested separately from the view. |
| Forgetting the weekly refresh and finding the iPhone app won't open | High, low impact | The Mac renews it by itself and warns when it can't (section 11). Data is safe; one command fixes it. |
| App Groups unavailable on the free account → no widgets or share extension | Low–medium | Checked in Phase 0; those features are post-MVP and optional. |
| Thousands of small files slow down the first sync on a new device | Low at personal scale | Only changed files are parsed; old completed todos can later be compacted into yearly archive files. |
| Scope creep (this plan is large) | High | Phases 0–6 are the MVP; everything else waits until you've used it for two weeks. |

---

## 14. If you publish later

Publishing on the App Store requires the paid Developer Program regardless, so that is the moment the zero-cost rule would be revisited. What would be added then: onboarding for strangers, a privacy policy and App Privacy details, lower OS targets, localisation, App Store assets, a pricing model, crash reporting. The folder-based design can stay (plenty of shipping apps sync this way) or gain CloudKit as a second transport; the file format remains the contract either way.

---

## 15. The "Later" phases (11–19)

Written 2026-12-22, after phases 1–10 were built. It replaces the single "Later" row of the roadmap. Everything here was planned against the code as it is now, and most platform facts in 15.1 were checked on this Mac (M1 Pro, macOS 27.2.1, Xcode 27.3); the table says which ones come from published sources instead.

Rules that stay in force: zero cost (section 0), nothing silently lost (7.2), and one or two sessions per phase, each ending in something you can run.

### 15.1 What I checked, and what it changes

| Fact | How I know | What it changes |
|---|---|---|
| **The iPhone 13 cannot run Apple's on-device language model.** It needs an A17 Pro (iPhone 15 Pro) or newer. | Published device lists; to confirm on the phone with `SystemLanguageModel.default.availability` | AI features run **on the Mac only**. Their results are ordinary notes, tags and todos, so they reach the iPhone through sync. |
| On this Mac the model is available and supports English, German and Vietnamese. It reads and writes at most **4,096 tokens** at a time, roughly 3–4 characters per token. | Ran it | Long notes have to be processed section by section. |
| **Its output is not reliable enough to apply by itself.** From one English note it made two wrong todos ("Sync with Lan", "Sync with Marc") and missed "book the room"; it summarised that English note in Spanish; its "summary" of a Vietnamese note was the note itself. The three todos from the Vietnamese note were right. | Ran it on two short sample notes, so an indication, not a measurement | Nothing is applied without your review, and each feature must pass a test on real notes before it ships (Phase 17). |
| Apple's larger cloud model needs an entitlement that is tied to the paid Developer Program. | Third-party guides; not confirmed on Apple's own page | Out, under the zero-cost rule. |
| Averaging Apple's built-in text embeddings found the right note first in **4 of 8** test searches; both Vietnamese searches failed. | Ran it on 6 sample notes | Search by meaning is not a given. Phase 18 starts with a test that may end it. |
| Text recognition and document recognition both support Vietnamese, English and German. | Asked the framework | Scanning works for your languages. |
| `SpeechTranscriber` has no Vietnamese; `DictationTranscriber` does. | Asked the framework | Voice notes use `DictationTranscriber`. |
| The Mac app cannot keep a key protected by Touch ID: it is signed without a team ("ad hoc"), and the keychain refuses (error −34018). | Ran it | Locked notes take the password each time. For a forgotten password the Mac keeps the key in the login keychain, and the app itself asks for Touch ID first (Phase 19). |
| Tables written by other apps survive in a note as plain text, **except that `\|` inside a cell loses its backslash when the note is saved**, which adds a stray column. | Ran the parser and writer | A small existing bug, fixed in Phase 11 rather than waiting for table support. |
| All 255 package tests pass, and so do the performance tests. | Ran them | Phase 11 starts from a good state. |

### 15.2 Order at a glance

| # | Phase | Size | Needs | Done when |
|---|---|---|---|---|
| **11** | **Settle in** | 1–2 sessions, then two weeks of use | — | The checklist is ticked on your real Mac and iPhone, and your real notebook is in use. |
| **12** | **Import from Apple Notes and Reminders** | 1 | 11 | A folder of your Apple Notes arrives with its images; your Reminders lists arrive as todos. |
| **13** | **Board and calendar views** (built) | 2 | 11 | You can drag a todo to "In Progress", or to Thursday, and the other device agrees. |
| **14** | **Calendar events and planning the day** | 1–2 | 13 | Today shows your meetings, and you can fill the gaps between them with todos. |
| **15** | **Slash menu and tables** | 2 | 11 | You can make and edit a table on both devices, and it is an ordinary Markdown table on disk. |
| **16** | **Scanning, text in images, voice notes** | 2 | 15 | A photographed page is found by a word printed on it. |
| **17** | **AI on the Mac: todos, titles, tags, summaries** | 2 | 16 for voice notes only | On your own test notes, at least 80% of the suggestions are ones you keep. |
| **18** | **Search by meaning, "ask my notes", daily briefing** | 1–2 | 17 | Passes the test at its start, or is dropped. |
| **19** | **Locked notes** (built) | 2 | your decision (15.4) | A locked note's text is in no file, index or widget. |

Why this order: 11 and 12 are what stands between you and daily use. 13 and 14 improve the part of the app you touch most, with little technical risk. 15 comes before 16 because a scanned page can contain a table. AI comes late because its quality is the least certain. Locked notes come last because they are the only feature here that can lose a note for good.

You can stop after any phase. After 11, only the "Needs" column is binding; the rest is preference.

### 15.3 The phases

#### Phase 11 — Settle in

No new features. The README still lists real-device checks and leftovers, and Phase 10 is not committed yet.

1. **Commit Phase 10.** 49 changed files and 18 new files or folders are uncommitted on `main`.
2. **Run [docs/sync-checklist.md](docs/sync-checklist.md) on the real devices** and record the delays. Its step 5 (large attachment) says "not testable yet"; attachments exist now, so update and run it. Include the checks that need a real iPhone: App Groups on the free team (widgets and share sheet depend on them), VoiceOver by ear, and speed.
3. **Fix the `\|` bug** in table cells (15.1), with round-trip tests for tables.
4. **Faster start.** Launch takes about 950 ms against a target of 500 ms. Also, with 7,000 files, each sync pass holds up the interface for about 140 ms, and a pass runs every 30 seconds: move that work off the main thread.
5. **Clean up unused attachments.** `AttachmentFiles.unreferenced` finds them, but the app never calls it. (Removing a note for good does delete its own attachments since December 2026; what is left are those of notes removed before that, or removed while locked, and files never linked.) An attachment can reach a device before the note that uses it, so delete only when all of these hold: the file is older than 30 days; no note, todo, project, template, trashed item or kept version refers to it; and no download is pending. Mac only, with a count and a confirmation the first time.
6. **Small leftovers:** drag and drop into the iPhone editor; tag colours (stored in `meta/settings.json`).
7. **Use it for two weeks** (the rule from section 13) and write down what annoys you. That list outranks everything below.

#### Phase 12 — Import from Apple Notes and Reminders

- **Apple Notes.** Notes on the Mac can export a selection as Markdown (select all in a folder, then File ▸ Export as ▸ Markdown; newer versions may call it Export To), with images in a folder next to it. Our importer already reads the text but **ignores images and files**, so their links would break. Teach it to follow relative links, copy each file through `AttachmentFiles.store(copyOf:)` and rewrite the link. Handle Obsidian's `![[image.png]]` too, since the same work covers it.
- What the Notes export reportedly loses: the original dates, and the folder structure when you export several folders at once. So export folder by folder, and start the phase with one real export to see what tables and checklists look like.
- **Reminders.** Choose lists, preview the count, import. Title, notes, due date, alerts, priority, completion and repeat rules map onto our fields; each list becomes a project, or a tag if you prefer. Apple gives apps no access to subtasks or tags, so those are lost, and the preview says so. The mirror's own "Notebook" list is excluded.
- Importing twice must not duplicate reminders: keep the source identifier in the todo's front matter (`imported-from`), which older builds preserve.
- **Tests:** a sample Notes export with images, a missing image and a name with spaces and accents.

#### Phase 13 — Board and calendar views

> Built on 2026-12-22, before Phase 11. It goes a little further than the text below: Inbox, Today and Someday also have a board, Upcoming and Anytime a board and a calendar, a board can have columns by priority or project, and every list has sorting and filters of its own.

Both are other ways to look at an existing list, not new places: a List / Board / Calendar switch on projects, saved filters and areas, plus Calendar on Upcoming. The choice is remembered per device.

- **Board.** Columns: To Do, In Progress, Done (last 7 days). Cancelled stays hidden. Dropping a card calls the same code as the checkbox, so repeating todos, linked checklist lines, Undo and the "Completed" message keep working. Order within a column uses the existing `order` key: one file written per move.
- "In Progress" exists today but can only be set in the detail view. Add it to the context menu, the Todo menu and the command palette.
- **Calendar.** Month and week. A todo sits on its start date; a deadline shows as a flag on its own day. Dragging the todo changes the start, dragging the flag changes the deadline, and the time of day is kept. A side tray holds todos without a date.
- Repeating todos show their future dates as faint, fixed marks computed from the rule, because only the next one exists as a file.
- **iPhone:** the board shows one column at a time and you swipe between them; the calendar is a month strip over a day list. Every drag also has a menu equivalent, for VoiceOver and for small screens.
- **Tests:** the column and day-grid logic is plain Swift in the package; the views stay thin.

#### Phase 14 — Calendar events and planning the day

- **Events, read-only.** Off by default and set per device: allow access, then choose calendars. Shown in Today, the calendar view and the menu bar popover. Events are never written to the folder or the index.
- iOS and macOS have no read-only permission, so the system prompt asks for full calendar access. The app's own explanation has to say that it only reads.
- **Check first on the Mac:** permissions may be tied to the exact build because the app is signed ad hoc, so every reinstall could ask again. If so, sign the Mac app with the free Personal Team. That would also settle Reminders access, and Phase 19 needs it.
- **Time estimate:** an optional `estimate: PT45M` in the todo file, `~45m` in quick add. Builds that don't know the field keep it.
- **Plan my day:** overdue and unplanned todos on one side, the day with your meetings on the other. Drag a todo to a time to set its start. A line shows planned against free hours.
- **"Suggest a plan"** fills the gaps by deadline, priority and estimate. These are fixed rules, not AI, so it works on the iPhone and always gives the same answer. You see the plan before it is applied, and one Undo takes it back.

#### Phase 15 — Slash menu and tables

**Slash menu first; it is small.** Typing `/` at the start of a line or after a space lists the blocks and inserts you already have (heading, checklist, code, image, note link, date, template). It reuses the code that suggests notes after `[[`, keyboard control included. `/` never triggers inside a word, a link, a date such as 12/1, or code, and Escape leaves the `/` as typed.

**Tables:**

- On disk: a standard Markdown table. Builds without this phase show it as text and keep it.
- In the note: one object on its own line, drawn as a grid, the way images work today. A click or tap opens a table editor (popover on the Mac, sheet on the iPhone) with Tab and Return to move, and add, delete, move and align for rows and columns.
- **Why not type directly in the grid:** the text system the editor is built on (TextKit 2) has no table layout. The older one has it only on the Mac, and switching back would mean giving up our custom drawing. A separate table editor is far less work and risk. Revisit it if it annoys you in daily use.
- Places that must learn about tables: parser, writer, plain text for search, note links and attachments inside cells, tidy export, PDF and HTML, version history, VoiceOver ("Table, 3 columns, 4 rows").
- Pasting cells from Numbers, Excel or Google Sheets makes a table.
- **Tests:** round trips including `\|`, empty cells, links in cells and uneven rows, plus tables written by Obsidian and Apple Notes.

#### Phase 16 — Scanning, text in images, voice notes

- **Scan (iPhone):** "Scan Document" beside Take Photo, using Apple's scanner, saved as one PDF. "Scan as Text" instead turns the page into headings, lists and tables in the note.
- **Scan to the Mac:** try the system's "Insert from iPhone" menu, which may work in our text view with little code.
- **Text in images and PDFs becomes searchable,** in app search and Spotlight. The recognised text stays in the local index and is never written to the folder. Each device works through its images in the background while idle and charging.
- **Voice note:** record into a note. The audio is an attachment and the transcript appears as text below it. First check that Vietnamese dictation works offline on the iPhone 13; if it doesn't, the iPhone records and the Mac transcribes.
- Audio is never deleted automatically. Show its size, because it counts against the free 5 GB.

#### Phase 17 — AI on the Mac

- **One small interface** (`AIProvider`, as in 8.2) with Apple's on-device model behind it. Where the model is unavailable, as on your iPhone, the commands don't appear at all.
- **Features, in this order:** todos from a note → title and tags, preferring tags you already use → summary → a voice transcript turned into a structured note. Smart scheduling is not here; Phase 14 covers it without AI.
- **Always a proposal.** Todos appear as a list with checkboxes and nothing is ticked for you. Accepting is one Undo step, and the note's previous version is kept in its history.
- **Dates are not the model's job.** It copies the words ("trước thứ Sáu", "tomorrow") and the quick-add parser turns them into a date. That parser knows only English, so this phase adds Vietnamese date words, which improves quick add as well.
- **State the language explicitly** in every request, detected from the note. Leaving it to the model is what produced the Spanish summary.
- **Test before building the interface:** about 20 of your real notes, English and Vietnamese, with the answers you would want, kept outside the repository. A feature ships only if you would keep at least 80% of its suggestions. One that fails is left out, not shipped with a warning.
- **Free alternative that works today:** Claude Code pointed at the notebook folder can do all of this with a much stronger model. If the on-device results disappoint, make that easier instead: a short guide to the file format in the folder, and a few ready-made prompts.

#### Phase 18 — Search by meaning, "ask my notes", daily briefing

- **Start with a test:** 30 searches you would really make, in both languages, against your own notes. Compare the system's Spotlight search, which already holds our notes, with Apple's embeddings. My attempt to test Spotlight from the command line returned nothing at all, so it says nothing either way; this must run inside the app.
- **Rule:** the right note must be in the top 3 for at least 80% of the searches. Otherwise stop, and keep today's word search, which is fast and predictable.
- **If it passes:** matches by meaning appear in a separate group below the exact ones, and never replace them.
- **"Ask my notes" (Mac):** the model answers using only notes found by that search, and links every note it used. With no matching note it says so instead of answering.
- **Daily briefing (Mac):** overdue and today's todos, meetings, and notes changed yesterday, in the menu bar popover. The list is assembled by ordinary code. The model may add one sentence on top, and the briefing works without it.

#### Phase 19 — Locked notes

Built in December 2026. The folder holds readable files in iCloud Drive with a copy in Google Drive, so hiding a note behind Face ID in the app would protect nothing. It is real encryption.

- **One password for all locked notes**, the same on every device. It is stretched with PBKDF2-SHA256 (600,000 rounds) and only encrypts a random 256-bit key, kept in `meta/keys/<id>.json`; that key encrypts the notes (AES-256-GCM). So a new password rewrites one small file, and never touches a note. *Changed from the first plan*, where every note carried its own key.
- **The password can be reset at any time** in the settings: with the current one, or, if it is forgotten, with Face ID, Touch ID or the device's passcode on a device where it was entered before (the key is in that device's keychain and never syncs). *Changed from the first plan*, where a forgotten password meant the note was gone. The price: whoever can unlock such a device can set a new password. On a device that never had it, or once all of them are erased, a forgotten password still loses the notes.
- Face ID and Touch ID never open a note by themselves; that takes the password.
- The text is encrypted inside the note's normal file, its images and files as `<id>.<ext>.locked`. Title, tags, folder, dates and todos made from its lines stay readable.
- Whether a note is locked follows from its body alone, so a merge can't get it wrong. Locked on one device and edited on another: the locked side wins, the other goes into the version history, encrypted.
- Two devices that chose a password before they synced have two keys; each opens with its own password until a new one is set, which then opens both.
- With the first password the folder's format number goes from 1 to 2. Older versions then refuse to sync instead of damaging the encrypted text.
- **Everywhere the text goes is closed:** the index (text, preview, links, the last synced copy), version history, Spotlight, widgets, Shortcuts, exports and attachments. SQLite keeps replaced values in its files for a while, so the index is written out afresh after locking; a test searches the database files for the old text. Recognised image text and AI (phases 16 to 18) have to keep to this.
- Notes lock again with Lock Now, with the device, on Mac sleep, and five minutes after leaving the app.
- Locking cannot reach old copies: Google Drive and iCloud may keep earlier versions of the file for a while. The app says so when you choose the password.
- Claude Code and other tools cannot read locked notes. Templates can't be locked.

### 15.4 Decisions for you

| # | Question | My recommendation | When to choose otherwise |
|---|---|---|---|
| 1 | **Do you use an iPad?** | Assume not. The iPad keeps the iPhone layout, and handwriting is dropped. | If you do, a two- or three-column iPad layout becomes its own phase after 13, and handwriting (PencilKit) one after 16. |
| 2 | **Do you need locked notes?** Yes (December 2026), with one password that can be reset. | Skip Phase 19. Keep passwords in Apple's Passwords app and the odd private note in Apple Notes, which can lock notes. | If private notes must live here and you accept that a forgotten password loses them. |
| 3 | **Will you replace the iPhone 13 soon?** | Plan for Mac-only AI. | An iPhone 15 Pro or newer can run Phase 17 too, with no redesign. |
| 4 | **Publish on the App Store?** | Not now. It costs $99 a year and is a project of its own (section 14). | If you do, the first step is to fill the String Catalog. So far it only holds the singular and plural of sentences that count. |

### 15.5 Risks in these phases

| Risk | Likelihood | Mitigation |
|---|---|---|
| Building more before using what exists | High | Phase 11 ends with two weeks of real use, and the list from those weeks goes first. |
| On-device AI not good enough | High | The 80% rule, tested before the interface is built; Claude Code on the folder as the alternative. |
| Table work damages existing notes | Low, serious | Round-trip tests come first; version history keeps the text from before each editing session. |
| Attachment clean-up deletes something still needed | Low, serious | The conditions in Phase 11; Mac only; confirmation the first time. |
| Scans and recordings fill the free 5 GB of iCloud | Medium | Show sizes and the folder's total; clean up unused files. |
| Locked text leaks through a forgotten path | Medium | The search-everywhere test in Phase 19. |

---

## References

- [Providing access to directories (Apple)](https://developer.apple.com/documentation/uikit/providing-access-to-directories) — the folder-picker + bookmark mechanism the sync design relies on.
- [Cloud saves through an iCloud Drive folder (NX2Apple PR)](https://github.com/LNPANDY/NX2Apple/pull/185) and [document-archive: choose where the archive is stored](https://github.com/pklnx/document-archive/issues/8) — other projects using a picked iCloud Drive folder with free signing; notes on placeholder files.
- [Folder picker and third-party providers (Apple Developer Forums)](https://developer.apple.com/forums/thread/120257) and [Mindwtr: unable to select Google Drive as sync folder](https://github.com/dongdongbh/Mindwtr/issues/210) — why Google Drive is not the iPhone sync path.
- [Apple Developer Program: free vs paid](https://expo.dev/blog/apple-developer-program-explained-free-vs-paid) and [iPhone signing: free vs paid](https://www.mobilefarm.ai/iphone-developer-mode-and-signing/) — free-account limits (no iCloud/push, 7-day expiry, 10 App IDs, 3 devices).
- [BreakTimer (App Groups + widgets on a Personal Team)](https://github.com/arsph/BreakTimer) and [Signing with a free Personal Team](https://zudo-tauri-wisdom.takazudomodular.com/docs/mobile/ios-signing-free-team/) — the conflicting reports on App Groups.
- [Using rich text in the TextEditor with SwiftUI](https://www.createwithswift.com/using-rich-text-in-the-texteditor-with-swiftui/) and [Apple Developer Forums: TextEditor and text attachments](https://developer.apple.com/forums/thread/787898) — basis for the editor decision.
- [Xcode 27 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes) — toolchain requirements.
- [iOS 27 supported devices (TechPP)](https://techpp.com/2026/06/09/ios-27-supported-devices-list/) and [iOS 27 (Wikipedia)](https://en.wikipedia.org/wiki/IOS_27) — the iPhone 13 runs iOS 27 without Apple Intelligence (15.1).
- [Private Cloud Compute in the Foundation Models framework (Ivan Magda)](https://ivanmagda.dev/posts/foundation-models-private-cloud-compute/) — the entitlement Apple's cloud model needs (15.1).
- [Exporting Apple Notes in bulk](https://harbor.my/blog/export-apple-notes/) and [Apple Notes to Markdown (Skysa)](https://skysa.com/move/apple-notes) — what the built-in Markdown export keeps and loses (Phase 12).
- [Core Spotlight natural language search in iOS 27](https://ecorpit.com/core-spotlight-natural-language-search-spotlightsearchtool/) and [Support semantic search with Core Spotlight (WWDC24)](https://developer.apple.com/videos/play/wwdc2024/10131/) — the search candidates in Phase 18.
