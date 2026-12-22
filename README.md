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
| 6 — Search, organisation, hardening | Built: global search (every word must match, "quoted phrases", `#tag` filters; titles, note text, todo notes, projects; archived notes included and labelled) with highlighted matches and a snippet of the matching line, 11 ms over 5,000 notes in tests; iPhone search tips with tag shortcuts; Mac ⌥⌘F. Archive for notes (own list, out of All Notes/folders/Pinned/tags, still searchable). Recently Deleted gets Delete Now and Empty (removed from the folder and every device in the next pass). Version history per note and todo: the losing side of every conflict, a snapshot before each editing session (≤ 1 per 10 min, 50 kept), and what a restore replaced; restore with one tap. Conflict mark on rows and a banner on the note/todo until you look. Sync hardening: readable sync errors, "items missing from the folder" now asks Keep/Remove (Keep pauses syncing), Rebuild Index from Folder, failure and download details in the sync menu, derived text recomputed when its logic changes, deletions from other devices now leave open lists at once. Tested on the iPhone 13 simulator (search, archive, Delete Now, a real conflict + restore, rebuild); Mac builds but its UI was not tried by hand. **Still to do by you:** the two-device checklist in [docs/sync-checklist.md](docs/sync-checklist.md), then switch to the real folder (same page). |
| 7 — Backup and export | Built: **Google Drive backup from the Mac** (Settings ▸ Backup: pick a folder, e.g. My Drive; a copy named like the sync folder is kept up to date ~10 s after each change and hourly; refuses a non-empty foreign folder, never empties the copy when the sync folder is unavailable, holds back mass deletions until you confirm). **Single-note export** as Markdown / PDF / plain text (note ▸ More ▸ Share As; on the Mac also Export As… with a save panel); PDFs are paginated A4 (Letter in the US). **Tidy export** (sync menu or File ▸ Export a Tidy Copy…): `Notes/<folders>/<Title>.md`, `Archived Notes/`, `Projects/[<Area>/]<Project>.md` with its todos as checklists, `Todos.md`. **Markdown import** (sync menu or File ▸ Import Markdown Files…, ⇧⌘I): files or folders (an Obsidian vault works; hidden folders skipped); a folder becomes a folder tree, front matter (title, tags, dates, pinned) is used and kept, a leading `# Heading` becomes the title. 19 new tests. Tested on the iPhone 13 simulator (import of a nested folder, Share As PDF, tidy export into Files). **Not tried by hand:** the Mac Settings backup section and Mac panels (logic is unit-tested), and a real Google Drive folder. |
| 8 — System integration | Built: **deep links** (`notebook://note/<id>`, `todo/<id>`, `list/today`, `new/todo`, `new/note`, `search/<text>`; `notebook-dev://` in Debug; Copy Link on notes and todos). **App Intents / Shortcuts**: Add Todo (parsed like quick add, optional list), New Note, Append to Note, Complete Todo, Open Note/Todo, Show List, Quick Add, Search; Siri phrases for the common ones. **iPhone widgets**: Today (small/medium/large, Lock Screen rectangular and inline; check off from the widget), Quick Add (Lock Screen circular and Home Screen), Pinned Note (pick a note); Control Center buttons New Todo / New Note. **Share extension** (iPhone): a page or text from Safari or any app becomes an Inbox todo (title + link in its notes) or a note. Extensions hand work to the app through a queue in the App Group, applied on the next launch, foreground or background refresh. **Spotlight**: notes and todos, kept in step with the index, open on tap. **Apple Reminders mirror** (per device, opt-in; iPhone sync menu or Mac Settings ▸ Reminders): todos with reminders become a "Notebook" list in Reminders, so alerts reach every device signed in to your iCloud, Watch included; completing in Reminders completes the todo and back; Notebook's own notifications stop on that device so nothing fires twice. 27 new tests. Tested on the iPhone 13 simulator: links, Today widget, share from Safari, Spotlight, Reminders mirror both ways. **Not tried:** a real device (App Groups on the free team — widgets and sharing need them), the widget hiding a checked-off row at once (the simulator only redrew after the app ran), the Mac Settings Reminders section and Mac Spotlight by hand. Mirror on one device only; edits made inside Reminders other than completing are replaced when the todo next changes. |
| 9 — Editor v2 and linking | Built: **images and files** in notes (iPhone: paste, Photo Library, Take Photo, Attach File from the "+" Insert button; Mac: paste, drag and drop, the Insert toolbar menu or the context menu). Each is copied once into `attachments/<id>.<ext>` (≤ 200 MB) and written as plain `![](../attachments/…)` / `[name](../attachments/…)` on its own line; images show inline (scaled, loaded off the main thread, iCloud placeholders downloaded), files as a chip; tap or double-click opens Quick Look. **Note links**: type `[[` for suggestions (existing notes, or "New note “…”"); stored as `[Title](../notes/<id>.md)` so renames never break them and other Markdown apps can follow them; raw `[[Title]]` from other apps also works and creates the note on tap. **Backlinks** ("Linked from") under every note. **Checklist line ↔ todo**: Make Todo from Line (edit menu, Insert menu, Mac context menu) adds a `^t-…` anchor and a todo pointing back; checking either side checks the other, renaming the todo renames the line; a badge on the line opens the todo, the todo shows "From “note”". **Daily note** (`notes/daily-YYYY-MM-DD.md`, same ID on every device so two devices never make two): Today's Note in the sidebar / Today tab, Go ▸ Today's Note (⇧⌘D), `notebook://daily`, Shortcuts Open/Append to Daily Note; a header with previous/next day and that day's todos. **Templates** (front matter `template: true`, one may be `template: daily`): Templates list with starter templates, New Note ▸ from template, placeholders `{{date}}`, `{{date:yyyy-MM-dd}}`, `{{time}}`, `{{weekday}}`, `{{title}}`. Tidy export rewrites note links to the exported paths; PDF/HTML export embeds images. 38 new tests. Tested on the iPhone 13 simulator: templates, daily note, make todo from line and both-way checking, `[[` suggestions, backlinks, a photo from the library. **Not done:** drag and drop into the iPhone editor, cleanup of attachments no note uses any more, link text updating when the target is renamed (the link itself keeps working), downloading web images. **Not tried by hand:** the Mac UI (builds; editor logic is unit-tested). |
| 10+ | Not started. |

## Layout

```
project.yml                 XcodeGen spec → TheNotebook.xcodeproj (generated, not committed)
Config/                     Base.xcconfig + your Local.xcconfig (team ID; not committed)
App/Shared/                 App entry, app model (sync triggers), navigation, lists, editors
App/macOS/                  Mac split-view shell, menu bar popover, quick-capture panel + hotkey, Settings
App/Shared/History/         version history viewer, conflict mark and banner
App/Shared/Export/          note export (share / save as), tidy export and import actions, backup state
App/Shared/Notes/           note list, note editor screen, daily note header, templates banner, link suggestions, backlinks
App/Shared/Integration/     deep links, extension inbox, widget snapshot, Spotlight + Reminders mirror wiring
App/Shared/Intents/         App Intents, entities and Shortcuts phrases
App/iOS/                    iPhone tab shell, quick add, search screen
Extensions/Widgets/         iPhone widgets and Control Center buttons (read the App Group snapshot)
Extensions/ShareExtension/  iPhone share sheet: queue a todo or note for the app
Packages/NotebookKit/
  NotebookCore              values, YAML/JSON front matter, record types, merge, fractional index, search query,
                            note export formats, tidy export layout, Markdown import, attachment and note-link
                            paths, templates, daily note IDs
  NotebookSync              folder access (coordinated, iCloud-aware), sync engine, bookmarks, watcher
  NotebookData              SwiftData index, the engine's local store, multi-record edits, smart lists,
                            search, version history, backlinks, daily notes, templates, line ↔ todo links
  NotebookEditor            the note editor: Markdown ↔ TextKit 2 text, input rules, toolbars, autosave,
                            images/files, [[ link suggestions, linked-todo badges
  NotebookServices          local notifications for reminders, backup mirror, export/import file I/O, PDF,
                            Spotlight indexer, Apple Reminders mirror (EventKit), attachment storage
  NotebookShared            Foundation-only bits the extensions share with the app: deep links,
                            the App Group inbox, the widget snapshot
scripts/install-iphone.sh   weekly iPhone refresh (Release app)
scripts/install-mac.sh      build the Release app and install it in /Applications
docs/sync-checklist.md      the manual two-device checklist, and switching to the real folder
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

The iPhone app and its extensions share the App Group `group.<bundle id prefix>.notebook` (`.dev` in Debug).
The Mac app has none on purpose (an ad-hoc signed app asking for a group container triggers a privacy
prompt), so widgets and the share extension are iPhone-only.

## Phase 0 checks still to do on real devices

The full list, with expected results, is in [docs/sync-checklist.md](docs/sync-checklist.md). The device setup:

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and set `DEVELOPMENT_TEAM`.
2. Create `iCloud Drive/Notebook Dev`. Run the Debug app on the Mac (⌘R in Xcode) and pick it.
3. Install on the iPhone with `./scripts/install-iphone.sh` (this installs the Release app, which needs a
   folder *without* the "Dev" suffix; create `iCloud Drive/Notebook` for it, or run the Debug scheme
   on the phone from Xcode to share the Dev folder with the Mac).
4. Add a todo on one device, watch it appear on the other, and note the typical delay.
5. Evicted files (iPhone "Optimise Storage"), bookmark surviving relaunch and reinstall,
   a Google Drive folder in the iPhone picker, App Groups on the free team, the `TextEditor` spike (PLAN 9.1).
