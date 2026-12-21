# The Notebook

A personal notes + todo app for macOS and iOS, synced through a folder in iCloud Drive.
See [PLAN.md](PLAN.md) for the full product and technical plan.

## Status

| Phase | State |
|---|---|
| 0 — Setup and spikes | Project, packages, install script done. **Device spikes still to run** (see below). |
| 1 — File formats and sync engine | Done: formats, three-way merge, sync engine, SwiftData index, 50 tests. Debug UI for sync checks. |
| 2 — App shell and basic CRUD | Built: Mac three-column shell + menu commands, iPhone tab shell with quick add, CRUD for notes (plain text), todos, folders, projects, tags; Recently Deleted; search; sync status indicator. Needs a run on real devices. |
| 3 — Editor v1 | Built: block model ↔ Markdown (tolerant parser, minimal-escape writer, round-trip + property tests); TextKit 2 editor with inline marks, headings, lists (nesting, numbering), checklists, quote, code, divider, links; Markdown shortcuts as you type; Mac Format menu/toolbar, iPhone keyboard bar; autosave. Tested on the iPhone 13 simulator (autocorrect, auto-caps, Telex, fast typing) and with Mac editor tests. Needs a long-note feel check on real devices. |
| 4 — Todos and reminders | Built: quick-add parser (`Call the bank tomorrow 5pm !high #finance @Errands due fri`) with removable chips; times on start/deadline; subtasks; drag-to-reorder (one file rewritten per move); Upcoming grouped by day; complete with a short linger + Undo toast (and ⌘Z on the Mac); swipe Complete / When / Delete; Mac inline editing (double-click or Return), Todo menu (⌘↩ complete, ⌘T today, ⌥⌘T tomorrow); iPhone detail and "When" sheets; local notifications (64 soonest, Complete / Snooze 1 Hour / Tomorrow actions). Tested on the iPhone 13 simulator, including a reminder firing and Snooze from the notification. Mac UI not yet tried by hand. |
| 5 — Mac menu bar and quick capture | Built: menu bar popover (quick-add field with chips, today's todos you can check off, pinned and recent notes, sync status, Open Notebook, Settings, Quit); global hotkey (default ⌃⌥N, ⌃⌥⇧N in the Dev build; change it in Settings) opening a Spotlight-style panel over any app: Return files a todo, Tab switches to a note, ⌘Return adds and opens it, Esc clears then closes. Closing the window keeps the app in the menu bar; Settings has Open at Login and "Show in Dock when no window is open". Panel keys, filing, and window/Dock behaviour checked on the Mac through the debugger; not yet tried by hand (popover look, the hotkey itself, Open at Login). |
| 6+ | Not started. |

## Layout

```
project.yml                 XcodeGen spec → TheNotebook.xcodeproj (generated, not committed)
Config/                     Base.xcconfig + your Local.xcconfig (team ID; not committed)
App/Shared/                 App entry, app model (sync triggers), navigation, lists, editors
App/macOS/                  Mac split-view shell, menu bar popover, quick-capture panel + hotkey, Settings
App/iOS/                    iPhone tab shell, quick add
Packages/NotebookKit/
  NotebookCore              values, YAML/JSON front matter, record types, merge, fractional index
  NotebookSync              folder access (coordinated, iCloud-aware), sync engine, bookmarks, watcher
  NotebookData              SwiftData index, the engine's local store, multi-record edits, smart lists
  NotebookEditor            the note editor: Markdown ↔ TextKit 2 text, input rules, toolbars, autosave
  NotebookServices          local notifications for reminders
scripts/install-iphone.sh   weekly iPhone refresh
```

## Build and test

Xcode is installed but not selected on this Mac, so prefix commands with `DEVELOPER_DIR`
(or run `sudo xcode-select -s /Applications/Xcode.app` once).

```bash
cd Packages/NotebookKit && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

```bash
xcodegen generate && open TheNotebook.xcodeproj
```

Debug builds are a separate app ("Notebook Dev") with their own index, and they only accept a
sync folder whose name ends in "Dev" (e.g. `iCloud Drive/Notebook Dev`).

## Phase 0 checks still to do on real devices

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and set `DEVELOPMENT_TEAM`.
2. Create `iCloud Drive/Notebook Dev`. Run the Debug app on the Mac (⌘R in Xcode) and pick it.
3. Install on the iPhone with `./scripts/install-iphone.sh` (this installs the Release app, which needs a
   folder *without* the "Dev" suffix; create `iCloud Drive/Notebook` for it, or run the Debug scheme
   on the phone from Xcode to share the Dev folder with the Mac).
4. Add a todo on one device, watch it appear on the other, and note the typical delay.
5. Evicted files (iPhone "Optimise Storage"), bookmark surviving relaunch and reinstall,
   a Google Drive folder in the iPhone picker, App Groups on the free team, the `TextEditor` spike (PLAN 9.1).
