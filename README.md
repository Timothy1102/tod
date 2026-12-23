# Tod

A personal notes + todo app for macOS and iOS, synced through a folder in iCloud Drive.
Called "Notebook" until December 2026: the project, packages, bundle IDs, `notebook://` links and existing
sync folders keep that name, so updating keeps all data.
See [PLAN.md](PLAN.md) for the full product and technical plan.

## Status

| Phase | State |
|---|---|
| 0 — Setup and spikes | Project, packages, install script done. **Device spikes still to run** (see below). |
| 1 — File formats and sync engine | Done: formats, three-way merge, sync engine, SwiftData index, 50 tests. Debug UI for sync checks. |
| 2 — App shell and basic CRUD | Built: Mac three-column shell + menu commands, iPhone tab shell with quick add, CRUD for notes (plain text), todos, folders, projects, tags; Recently Deleted; search; sync status indicator. Needs a run on real devices. |
| 3 — Editor v1 | Built: block model ↔ Markdown (tolerant parser, minimal-escape writer, round-trip + property tests); TextKit 2 editor with inline marks, headings, lists (nesting, numbering), checklists, quote, code, divider, links; Markdown shortcuts as you type; Mac Format menu/toolbar, iPhone keyboard bar; autosave. Tested on the iPhone 13 simulator (autocorrect, auto-caps, Telex, fast typing) and with Mac editor tests. Needs a long-note feel check on real devices. |
| 4 — Todos and reminders | Built: quick-add parser (`Call the bank tomorrow 5pm !high #finance @Errands due fri`) with removable chips; times on start/deadline; subtasks; dated comments (searchable, merged one by one across devices); drag-to-reorder (one file rewritten per move); Upcoming grouped by day; complete with a short linger + Undo toast (and ⌘Z on the Mac); swipe Complete / When / Delete; Mac: a click or Return opens the todo in a dialog, a right-click only shows its menu, ⌘-click, ⇧-click and ⌘A choose several todos or notes to change at once, Delete removes with Undo, Todo menu (⌘↩ complete, ⌘T today, ⌥⌘T tomorrow, ⌘D duplicate); overdue todos have their own group with Move All to Today; projects can be completed, archived and reopened; iPhone detail and "When" sheets; local notifications (64 soonest, Complete / Snooze 1 Hour / Tomorrow actions). Tested on the iPhone 13 simulator, including a reminder firing and Snooze from the notification. Mac UI not yet tried by hand. |
| 5 — Mac menu bar and quick capture | Built: **menu bar popup**: every todo (by date, project, priority or status; completed ones folded away) and every note, each with a list and its details side by side; add, edit, complete and delete todos, write, create and delete notes (Undo after deleting), search both. Todos as a list or as a **board** (⌃⌘1 / ⌃⌘2 or the switch at the top), with columns by status, priority or project. Drag its edges to resize it, drag the line between the panes; it remembers its size, opens again as you left it, and shows one pane at a time when narrow. ⌘1 / ⌘2 todos / notes, ⌘N new note, ⇧⌘N new todo, ⌘F search, ⌘↩ complete, ⌘O open in the main window, Esc back or close; global hotkey (default ⌃⌥N, ⌃⌥⇧N in the Dev build; change it in Settings) opening a Spotlight-style panel over any app: Return files a todo or a note (⌘1 / ⌘2 or the switch), Tab goes to the description, ⌘Return adds and opens it, Esc clears then closes. Closing the window keeps the app in the menu bar; Settings has Open at Login and "Show in Dock when no window is open". The popup was checked on the Mac with a scripted copy of the app; panel keys, filing, and window/Dock behaviour through the debugger. Not yet tried by hand: the popup on a second display, the hotkey itself, Open at Login. |
| 6 — Search, organisation, hardening | Built: global search (every word must match, "quoted phrases", `#tag` filters; titles, note text, todo notes, projects; archived notes included and labelled) with highlighted matches and a snippet of the matching line, 11 ms over 5,000 notes in tests; iPhone search tips with tag shortcuts; Mac ⌘F (inside a note it finds in the note; ⌥⌘F always searches everything). Archive for notes (own list, out of All Notes/folders/Pinned/tags, still searchable). Recently Deleted gets Delete Now and Empty (removed from the folder and every device in the next pass). Version history per note and todo: the losing side of every conflict, a snapshot before each editing session (≤ 1 per 10 min, 50 kept), and what a restore replaced; restore with one tap. Conflict mark on rows and a banner on the note/todo until you look. Sync hardening: readable sync errors, "items missing from the folder" now asks Keep/Remove (Keep pauses syncing), Rebuild Index from Folder, failure and download details in the sync menu, derived text recomputed when its logic changes, deletions from other devices now leave open lists at once. Tested on the iPhone 13 simulator (search, archive, Delete Now, a real conflict + restore, rebuild); Mac builds but its UI was not tried by hand. **Still to do by you:** the two-device checklist in [docs/sync-checklist.md](docs/sync-checklist.md), then switch to the real folder (same page). |
| 7 — Backup and export | Built: **Google Drive backup from the Mac** (Settings ▸ Backup: pick a folder, e.g. My Drive; a copy named like the sync folder is kept up to date ~10 s after each change and hourly; refuses a non-empty foreign folder, never empties the copy when the sync folder is unavailable, holds back mass deletions until you confirm). **Single-note export** as Markdown / PDF / plain text (note ▸ More ▸ Share As; on the Mac also Export As… with a save panel); PDFs are paginated A4 (Letter in the US). **Tidy export** (sync menu or File ▸ Export a Tidy Copy…): `Notes/<folders>/<Title>.md`, `Archived Notes/`, `Projects/[<Area>/]<Project>.md` with its todos as checklists, `Todos.md`. **Markdown import** (sync menu or File ▸ Import Markdown Files…, ⇧⌘I): files or folders (an Obsidian vault works; hidden folders skipped); a folder becomes a folder tree, front matter (title, tags, dates, pinned) is used and kept, a leading `# Heading` becomes the title. 19 new tests. Tested on the iPhone 13 simulator (import of a nested folder, Share As PDF, tidy export into Files). **Not tried by hand:** the Mac Settings backup section and Mac panels (logic is unit-tested), and a real Google Drive folder. |
| 8 — System integration | Built: **deep links** (`notebook://note/<id>`, `todo/<id>`, `list/today`, `new/todo`, `new/note`, `search/<text>`; `notebook-dev://` in Debug; Copy Link on notes and todos). **App Intents / Shortcuts**: Add Todo (parsed like quick add, optional list), New Note, Append to Note, Complete Todo, Open Note/Todo, Show List, Quick Add, Search; Siri phrases for the common ones. **iPhone widgets**: Today (small/medium/large and the full-page extra large, which adds upcoming todos; Lock Screen rectangular and inline; check off from the widget), All Todos (every open todo by project; medium to full-page; can be set to one project), Quick Add (Lock Screen circular and Home Screen), Pinned Note (pick a note); Control Center buttons New Todo / New Note. **Share extension** (iPhone): a page or text from Safari or any app becomes an Inbox todo (title + link in its notes) or a note. Extensions hand work to the app through a queue in the App Group, applied on the next launch, foreground or background refresh. **Spotlight**: notes and todos, kept in step with the index, open on tap. **Apple Reminders mirror** (per device, opt-in; iPhone sync menu or Mac Settings ▸ Reminders): todos with reminders become a "Tod" list in Reminders, so alerts reach every device signed in to your iCloud, Watch included; completing in Reminders completes the todo and back; Tod's own notifications stop on that device so nothing fires twice. 27 new tests. Tested on the iPhone 13 simulator: links, Today widget, share from Safari, Spotlight, Reminders mirror both ways. **Not tried:** a real device (App Groups on the free team — widgets and sharing need them), the widget hiding a checked-off row at once (the simulator only redrew after the app ran), the Mac Settings Reminders section and Mac Spotlight by hand. Mirror on one device only; edits made inside Reminders other than completing are replaced when the todo next changes. |
| 9 — Editor v2 and linking | Built: **images and files** in notes (iPhone: paste, Photo Library, Take Photo, Attach File from the "+" Insert button; Mac: paste, drag and drop, the Insert toolbar menu or the context menu). Each is copied once into `attachments/<id>.<ext>` (≤ 200 MB) and written as plain `![](../attachments/…)` / `[name](../attachments/…)` on its own line; images show inline (scaled, loaded off the main thread, iCloud placeholders downloaded), files as a chip; tap or double-click opens Quick Look. **Note links**: type `[[` for suggestions (existing notes, or "New note “…”"); stored as `[Title](../notes/<id>.md)` so renames never break them and other Markdown apps can follow them; raw `[[Title]]` from other apps also works and creates the note on tap. **Backlinks** ("Linked from") under every note. **Checklist line ↔ todo**: Make Todo from Line (edit menu, Insert menu, Mac context menu) adds a `^t-…` anchor and a todo pointing back; checking either side checks the other, renaming the todo renames the line; a badge on the line opens the todo, the todo shows "From “note”". **Daily note** (`notes/daily-YYYY-MM-DD.md`, same ID on every device so two devices never make two): Today's Note in the sidebar / Today tab, Go ▸ Today's Note (⇧⌘D), `notebook://daily`, Shortcuts Open/Append to Daily Note; a header with previous/next day and that day's todos. **Templates** (front matter `template: true`, one may be `template: daily`): Templates list with starter templates, New Note ▸ from template, placeholders `{{date}}`, `{{date:yyyy-MM-dd}}`, `{{time}}`, `{{weekday}}`, `{{title}}`. Tidy export rewrites note links to the exported paths; PDF/HTML export embeds images. 38 new tests. Tested on the iPhone 13 simulator: templates, daily note, make todo from line and both-way checking, `[[` suggestions, backlinks, a photo from the library. **Not done:** drag and drop into the iPhone editor, cleanup of attachments no note uses any more, link text updating when the target is renamed (the link itself keeps working), downloading web images. **Not tried by hand:** the Mac UI (builds; editor logic is unit-tested). |
| 10 — Power features and polish | Built: **Repeating todos**: `every day / weekday / 2 weeks / mon and thu / month` in quick add, a Repeat section in the todo, and Repeat in the list's context menu and the Mac Todo menu; counted from the date or from the day you complete it. Completing or cancelling one leaves it in the Logbook and makes the next (same ID on every device, so two devices never make two); missed days are skipped, subtasks come back unchecked, and reopening takes the next one away again unless you changed it. The next one is made only where you complete it in Tod, not when another program edits the file. **Areas** group projects in the sidebar (drag on the Mac, Move to Area everywhere) and have a page of their own. **Saved filters**: tags, dates, priority, projects, areas, completed or not, sorted; new todos added in a filter get its tag, project and so on. **Command palette** (Mac, ⌘K): open any note, todo, list, project, area, filter, folder or tag, or run a command; Link moved to ⇧⌘K. **Appearance** (Mac Settings ▸ Appearance; iPhone sync menu ▸ Appearance…): accent colour and note font (SF, New York, SF Mono, Rounded) follow you to every device; light/dark, text size (⌘+ / ⌘−) and line width are per device. **Accessibility**: rows read as one sentence, headings and checklist lines announced in notes with a check/uncheck action, completion announced, layouts checked at large Dynamic Type, Reduce Motion respected. **Performance** is in the table below. Fixed on the way: Mac shortcuts such as ⌘N did nothing until their menu had been opened once, checked boxes in Mac notes had no tick, a last code block was drawn too tall, "When" and "Deadline" had lost their labels. 35 new tests. Tested on the iPhone 13 simulator (repeating, areas, filters, appearance, large text) and on the Mac with a scripted copy of the app (palette, shortcuts, areas, Settings tabs, filter editor, checkboxes). **Not tried:** VoiceOver by ear on a device (only the accessibility tree was read), dragging projects between areas, the four line widths by eye, a real iPhone. **Not done:** tag colours. On the Mac the selected row in lists is violet, or the highlight colour chosen in System Settings, whatever accent is chosen in the app. |
| 13 — Board and calendar views | Built: every todo list has a **view options** button (Mac: popover; iPhone: sheet) with the layout, completed todos, grouping, sorting and filters by date, creation date, priority and tag. A dot marks what you changed, a bar above the list shows the active filters, Reset All puts everything back, and each list remembers its choice per device. **Board** (projects, saved filters, areas, Inbox, Today, Upcoming, Anytime, Someday): To Do, In Progress and Done (last 7 days, older ones on request), or columns by priority or project. Dropping a card runs the same code as the checkbox, so repeating todos, linked checklist lines and Undo keep working; its place in the column is one file written. On the Mac the board takes the list's and the note's space (so does a todo list) and makes room beside it for an open note; a card opens in a dialog; arrow keys choose a card, ⌥ + arrows move it, Return opens it, Esc closes it. On the iPhone one column shows at a time, with the next one peeking in; swipe, tap a column's name, or hold a card at the edge to change column. **Calendar** (projects, saved filters, areas, Upcoming, Anytime): month and week; a todo on its start date, its deadline as a flag on its own day, both can be dragged and keep their time; repeating todos show their next dates faintly; todos without a date wait in a side tray (Mac) or a section below the day (iPhone, where the month is a strip over the day's list). **In Progress** is in the context menu, the Todo menu and the command palette, and every drag has a menu equivalent. 25 new tests. Tested on the iPhone 13 simulator (moving cards between columns and within one, dragging a start date and a deadline, options, filters, dark mode, very large text) and on the Mac with a scripted copy of the app (layouts, keyboard moves, Undo, adding, filters, month and week). **Not tried:** dragging with a real mouse on the Mac, VoiceOver by ear, a real iPhone, two devices agreeing after a move. **Fixed on the way:** in the Mac list, Return in the “New todo” field opened the selected todo instead of adding the new one. The app stopped when the files of todos or notes disappeared from the folder while they were on screen (removed in Finder, or Recently Deleted emptied on another device). **Good to know:** pinned notes on Today show in the list layout only. |
| 19 — Locked notes, and view mode | Built: **View mode** (the eye in a note's toolbar; Mac View ▸ View Only, ⇧⌘E): the note can be read, copied and its links and files opened, but not changed; no typing, checkboxes, drops or title edits. Every note opens in edit mode. **Locked notes** (More ▸ Lock Note, a note's context menu, the command palette): the text, its earlier versions and its images and files are encrypted (AES-256-GCM) in the sync folder and on the device; title, tags, folder, dates and todos made from its lines stay readable. **One password** for all of them, on every device; it only protects the key in `meta/keys/`, so a new password rewrites one small file and no notes. Locked again with Lock Now, when the device locks (Mac: also sleep), or five minutes after leaving Tod; covered in the iPhone app switcher. **Reset Password** (Mac Settings ▸ Locked Notes; iPhone sync menu ▸ Locked Notes…) with the current password, or with Face ID, Touch ID or the device's passcode on a device where it was entered before. Search, Spotlight, widgets, Shortcuts and the tidy export never see the text (the export leaves locked notes out and says how many). If a note was locked on one device and edited on another, the locked side wins and the other is kept, encrypted, in Version History. The first password raises the folder's format to 2, so older versions of Tod stop syncing with it until they are updated. 32 new tests, one of which reads the database files for the old text. Tested on the iPhone 13 simulator (view mode, locking a note with an image, wrong password, editing, Lock Now, Remove Lock, a new password, version history, app switcher; no readable text left in the folder or the app's files). **Not tried:** the Mac windows by hand, the last step of a forgotten password (Face ID or passcode), locking with a real iPhone's lock, two devices. **Good to know:** copies iCloud Drive or Google Drive made before a note was locked are not changed; templates can't be locked. |

### Performance (PLAN.md 4.4)

Measured in December 2026 on the development Mac, optimised build, 5,000 notes. `PerformanceTests` and
`EditorPerformanceTests` print the figures (`perf: …`) and fail if something becomes much slower.

| Metric | Target | Measured |
|---|---|---|
| Cold launch to usable list | < 500 ms | **not met:** ~950 ms (was ~1.5 s); ~600 ms with an empty index |
| Hotkey → quick-capture panel | < 100 ms | 77–92 ms |
| Typing in a 20,000-word note | no dropped frames | 0.4–1.5 ms of work per keystroke; saving after a pause takes ~90 ms once (was ~150 ms) |
| Search across 5,000 notes | < 100 ms | 12–27 ms for words (was 258 ms for common ones), ~85 ms for a `#tag` on 1,000 notes |
| Local write after any edit | never awaited | ~20 ms to complete a todo; files are written in the background |

A search reads the newest 100 matches (title matches first) and says so when there are more. The first sync of
7,000 files takes about 15 s. iPhone hardware has not been measured.

## Layout

```
project.yml                 XcodeGen spec → TheNotebook.xcodeproj (generated, not committed)
Config/                     Base.xcconfig + your Local.xcconfig (team ID; not committed)
App/Shared/                 App entry, app model (sync triggers), navigation, lists, editors
App/macOS/                  Mac split-view shell, menu bar icon and popup, quick-capture panel + hotkey, command palette, Settings,
                            month and week calendar, the column widths each layout needs, the shortcuts window (⌘/)
App/Shared/Localizable.xcstrings  the singular of sentences that count ("1 note", "3 notes")
App/Shared/Appearance/      accent colour (the icon's violet by default), background colours, note font, text size, line width, light/dark
App/Shared/Todos/           todo lists and details, quick add, repeating, saved filters, view options (layout, sorting,
                            filters per list), board
App/Shared/History/         version history viewer, conflict mark and banner
App/Shared/Export/          note export (share / save as), tidy export and import actions, backup state
App/Shared/StorageUsage+App.swift  how much room everything takes (Mac Settings ▸ Sync & Backup, iPhone sync menu ▸ Storage…)
App/Shared/Notes/           note list, note editor screen, daily note header, templates banner, link suggestions, backlinks
App/Shared/Integration/     deep links, extension inbox, widget snapshot, Spotlight + Reminders mirror wiring
App/Shared/Intents/         App Intents, entities and Shortcuts phrases
App/Shared/Locking/         locked notes: password sheets, when they lock again, encrypting attachments
App/iOS/                    iPhone tab shell, quick add, search screen, calendar
Extensions/Widgets/         iPhone widgets and Control Center buttons (read the App Group snapshot)
Extensions/ShareExtension/  iPhone share sheet: queue a todo or note for the app
Packages/NotebookKit/
  NotebookCore              values, YAML/JSON front matter, record types, merge, fractional index, search query,
                            note export formats, tidy export layout, Markdown import, attachment and note-link
                            paths, templates, daily note IDs, recurrence, saved filters, palette matching,
                            view options, calendar grid, encryption of locked notes
  NotebookSync              folder access (coordinated, iCloud-aware), sync engine, bookmarks, watcher
  NotebookData              SwiftData index, the engine's local store, multi-record edits, smart lists,
                            search, version history, backlinks, daily notes, templates, line ↔ todo links, next occurrences, sidebar counts,
                            board columns and calendar days, locked notes and their password
  NotebookEditor            the note editor: Markdown ↔ TextKit 2 text, input rules, toolbars, autosave,
                            images/files, [[ link suggestions, linked-todo badges
  NotebookServices          local notifications for reminders, backup mirror, export/import file I/O, PDF,
                            Spotlight indexer, Apple Reminders mirror (EventKit), attachment storage, storage size,
                            the keys of locked notes in the keychain
  NotebookShared            Foundation-only bits the extensions share with the app: deep links,
                            the App Group inbox, the widget snapshot
scripts/install-iphone.sh   build the Release app and install it on the iPhone
scripts/auto-refresh-iphone.sh  on | off | status | now: the Mac renews the iPhone app before its free
                            7-day signature runs out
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

Debug builds are a separate app ("Tod Dev") with their own index, and they only accept a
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
