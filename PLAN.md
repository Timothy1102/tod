# The Notebook — Product & Technical Plan

> Working title: **The Notebook**. A personal notes + todo app for macOS and iOS, synced through a folder in iCloud Drive.
> Status: planning draft, written 2026-12-21, revised the same day for the **zero-cost constraint**. Nothing is implemented yet.

## How to use this document

- Section 0 states the zero-cost constraint and what it changes.
- Sections 1–4 describe **what** to build (features and UX).
- Sections 5–9 describe **how** (architecture, data and file formats, sync, editor, AI-readiness).
- Section 10 is the **roadmap**: phases sized so each one fits one or two implementation sessions and ends in something you can run.
- Section 11 lists **prerequisites** you must do yourself before Phase 0.
- Section 12 lists the **decisions I made on your behalf** that you should confirm or overrule.

---

## 0. The zero-cost constraint

**Rule: no paid Apple Developer Program, no paid services, no paid third-party products.** Free tools and open-source libraries are allowed (Xcode, XcodeGen, open-source Swift packages). I am assuming you already have an Apple ID with the free 5 GB of iCloud storage, since both of your devices use it.

What a free Apple ID ("Personal Team") cannot do, and what the plan does instead:

| Not available for free | Consequence | What the plan does instead |
|---|---|---|
| CloudKit, iCloud containers, iCloud key-value store | No "automatic" database sync | **Sync through plain files in a folder you pick in iCloud Drive.** No entitlement needed; iCloud Drive moves the files (section 7). |
| Push notifications | A device is not woken when the other one changes something | The app syncs when it is open, when it returns to the foreground, and opportunistically in the background. Reminders can optionally be mirrored into Apple Reminders so they fire everywhere (9.2). |
| iPhone builds that last | **An iPhone app signed with a free Apple ID stops launching after 7 days** | A one-command script rebuilds and reinstalls from the Mac; reinstalling over the app keeps its data. Budget ~1 minute a week (section 11). |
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
| Menu bar | SwiftUI `MenuBarExtra` (window style) + global hotkey + floating quick-capture panel | Native, small amount of code. |
| Project setup | **XcodeGen** (`project.yml`) + local Swift packages | The Xcode project is generated from a text file, so it can be created and changed from the command line. Most logic lives in packages that build and test with plain `swift test`. |
| Dependencies | As few as possible, all open source: `KeyboardShortcuts` (global hotkey), `swift-markdown` (Markdown parsing), `Yams` (YAML front matter) | Fewer moving parts, zero cost. |
| Signing / install | Free Apple ID. Mac: build and run locally. iPhone: install from the Mac, refresh weekly | Section 0. |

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
| Lock individual notes with Face ID / Touch ID | Later |

### 3.2 Todos

| Feature | Stage |
|---|---|
| Fields: title, rich notes, **status** (todo / in progress / done / cancelled), **priority** (none / low / medium / high), **start date** ("when I plan to do it"), **deadline** ("when it's due"), optional time on each, tags, project | MVP |
| **Reminders**: one or more per todo, absolute ("Tue 09:00") or relative ("1 day before deadline") | MVP |
| Smart lists: **Inbox**, **Today**, **Upcoming**, **Anytime**, **Someday**, **Logbook** (completed) | MVP |
| Projects (a list of todos with its own notes, deadline, progress ring) | MVP |
| Subtasks (simple checklist inside a todo) | MVP |
| Manual drag-to-reorder; overdue highlighting; swipe actions (complete, schedule, delete) | MVP |
| **Natural-language quick add**: `Call the bank tomorrow 5pm !high #finance` → parsed into fields, with live preview chips | MVP |
| Recurring todos (daily / weekly on chosen days / monthly / yearly / "N days after completion") | v1 |
| Convert a checklist line in a note into a todo (stays linked both ways) | v1 |
| Mirror reminders into Apple Reminders so alerts fire on every device (9.2) | v1 |
| Filters and saved views (by tag, priority, project, date range) | v1 |
| Areas (group projects: Work, Personal, …) | v1 |
| Kanban board by status (Mac/iPad), calendar view with drag-to-reschedule | Later |
| Show calendar events next to todos in Today (EventKit, read-only) | Later |
| Time estimates and a "plan my day" view | Later |

### 3.3 Capture — the part that makes it a daily habit

| Feature | Stage |
|---|---|
| **Mac menu bar popover**: quick-add field, today's todos (checkable), recent/pinned notes, open main window | MVP |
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

Under the zero-cost rule these run on Apple's **on-device model** (Foundation Models framework, free and private). A hosted model API costs money per use and stays out unless you decide otherwise. And because the data is a folder of Markdown, the Claude Code you already use can work with your notes and todos today, with no extra feature built.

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
├── App/                         # the single multiplatform app target (iPhone, iPad, Mac)
│   ├── Shared/                  # App entry, scenes, navigation, feature views
│   ├── macOS/                   # MenuBarExtra, quick-capture NSPanel, hotkey, launch-at-login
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
├── notebook.json                # format version, created date
├── notes/<id>.md                # one file per note
├── todos/<id>.md                # one file per todo
├── projects/<id>.md             # one file per project (it has its own notes)
├── meta/
│   ├── folders/<id>.json
│   ├── areas/<id>.json
│   └── settings.json            # settings that should follow you (accent colour, tag colours, …)
└── attachments/<id>.<ext>       # images and files; written once, never modified
```

Design rules, each one there to keep sync boring:

- **One record per file.** Two devices only touch the same file if you edit the same note or todo on both before they sync.
- **File names are stable IDs, not titles.** Renaming a note changes one line inside the file, never the file name, so there are no rename/move races. (The "tidy export" in 3.5 produces title-based names when you want them.)
- **No shared index file.** Nothing that every edit must also update.
- **Deletes are tombstones**: a `deleted:` timestamp in the file. That is also the Trash. Files are physically removed 30 days later.
- **Attachments are write-once**, so they can never conflict.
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

![](../attachments/5D1E….png)
```

- Body is CommonMark + task lists, with three small extensions: `==highlight==`, `<u>underline</u>`, and a trailing `^id` on a line that is linked to a todo.
- Unknown front-matter keys are preserved on save, so the format can grow and external tools can add their own fields.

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
recurrence: null             # e.g. { every: week, on: [mon, thu] }
order: "a3m"                 # fractional index for manual ordering
source: { note: 7C0E…, block: t-91b2 }
created: 2026-12-21T09:20:00Z
updated: 2026-12-21T09:20:00Z
completed: null
---
Ask about the transfer limit.
```

Details that matter:

- **IDs are UUIDs generated on the device**, stable forever, used in deep links and references.
- **Date-only values are stored as `2026-12-21`, not as an instant.** A deadline of "21 December" must not shift when you travel.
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

- `MenuBarExtra` with `.window` style hosts a SwiftUI popover (quick add, Today, recent notes).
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
| **Later** | | On-device AI features · kanban and calendar views · tables and slash menu · iPad layout polish · note locking · preparing for public release | |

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

**The weekly iPhone refresh.** With free signing the iPhone app stops launching 7 days after it was installed. With the phone on the same Wi-Fi or plugged in, one command rebuilds and reinstalls it:

```bash
./scripts/install-iphone.sh
```

Your data is unaffected (it is in iCloud Drive, and reinstalling over the app keeps its local index too). Never delete the app to "fix" an expiry — just reinstall over it. There are free community tools that automate this refresh in the background; they are optional and I'd only look at them if the weekly command becomes annoying.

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
| 8 | **App name** | "The Notebook" as working title | Yours to choose. |

---

## 13. Risks

| Risk | Likelihood | Mitigation |
|---|---|---|
| iCloud Drive behaves unexpectedly with a picked folder (slow propagation, evicted files, stale bookmark) | Medium | It is the first thing tested, on real devices, in Phase 0 — before any design depends on it. All access is coordinated and off the main thread; "not downloaded" is never treated as "deleted". |
| Sync bugs lose or duplicate data | Medium | Engine is pure logic with a scenario test suite; conflicts always preserve the losing version; the folder can be put under version control or mirrored to Google Drive as a safety net; keep using your current notes app until Phase 6 passes the checklist. |
| Custom editor takes longer than planned or feels janky | Medium | Own phase; staged scope; spike first; model/mapping logic is unit-tested separately from the view. |
| Forgetting the weekly refresh and finding the iPhone app won't open | High, low impact | Data is safe; one command fixes it. A reminder todo in the app itself, recurring weekly. |
| App Groups unavailable on the free account → no widgets or share extension | Low–medium | Checked in Phase 0; those features are post-MVP and optional. |
| Thousands of small files slow down the first sync on a new device | Low at personal scale | Only changed files are parsed; old completed todos can later be compacted into yearly archive files. |
| Scope creep (this plan is large) | High | Phases 0–6 are the MVP; everything else waits until you've used it for two weeks. |

---

## 14. If you publish later

Publishing on the App Store requires the paid Developer Program regardless, so that is the moment the zero-cost rule would be revisited. What would be added then: onboarding for strangers, a privacy policy and App Privacy details, lower OS targets, localisation, App Store assets, a pricing model, crash reporting. The folder-based design can stay (plenty of shipping apps sync this way) or gain CloudKit as a second transport; the file format remains the contract either way.

---

## References

- [Providing access to directories (Apple)](https://developer.apple.com/documentation/uikit/providing-access-to-directories) — the folder-picker + bookmark mechanism the sync design relies on.
- [Cloud saves through an iCloud Drive folder (NX2Apple PR)](https://github.com/LNPANDY/NX2Apple/pull/185) and [document-archive: choose where the archive is stored](https://github.com/pklnx/document-archive/issues/8) — other projects using a picked iCloud Drive folder with free signing; notes on placeholder files.
- [Folder picker and third-party providers (Apple Developer Forums)](https://developer.apple.com/forums/thread/120257) and [Mindwtr: unable to select Google Drive as sync folder](https://github.com/dongdongbh/Mindwtr/issues/210) — why Google Drive is not the iPhone sync path.
- [Apple Developer Program: free vs paid](https://expo.dev/blog/apple-developer-program-explained-free-vs-paid) and [iPhone signing: free vs paid](https://www.mobilefarm.ai/iphone-developer-mode-and-signing/) — free-account limits (no iCloud/push, 7-day expiry, 10 App IDs, 3 devices).
- [BreakTimer (App Groups + widgets on a Personal Team)](https://github.com/arsph/BreakTimer) and [Signing with a free Personal Team](https://zudo-tauri-wisdom.takazudomodular.com/docs/mobile/ios-signing-free-team/) — the conflicting reports on App Groups.
- [Using rich text in the TextEditor with SwiftUI](https://www.createwithswift.com/using-rich-text-in-the-texteditor-with-swiftui/) and [Apple Developer Forums: TextEditor and text attachments](https://developer.apple.com/forums/thread/787898) — basis for the editor decision.
- [Xcode 27 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes) — toolchain requirements.
