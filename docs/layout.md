# Folder layout

Where everything is. For the overview, see the [README](../README.md).

```
project.yml                 XcodeGen spec → Tod.xcodeproj (generated, not committed)
Config/                     Base.xcconfig + your Local.xcconfig (team ID; not committed)
App/Shared/                 App entry, app model (sync triggers), navigation, lists, editors
App/macOS/                  Mac split-view shell, menu bar icon and popup, quick-capture panel + hotkey, command palette, Settings,
                            month and week calendar, the column widths each layout needs, the shortcuts window (⌘/)
App/Shared/Localizable.xcstrings  the singular of sentences that count ("1 note", "3 notes")
App/Shared/Appearance/      accent colour (the icon's violet by default), background colours, note font, text size, line width, light/dark
App/Shared/Todos/           todo lists and details, quick add, repeating, saved filters, view options (layout, sorting,
                            filters per list), board and its sections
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
Packages/TodKit/
  TodCore                   values, YAML/JSON front matter, record types, merge, fractional index, search query,
                            note export formats, tidy export layout, Markdown import, attachment and note-link
                            paths, templates, daily note IDs, recurrence, saved filters, palette matching,
                            view options, calendar grid, encryption of locked notes
  TodSync                   folder access (coordinated, iCloud-aware), sync engine, bookmarks, watcher
  TodData                   SwiftData index, the engine's local store, multi-record edits, smart lists,
                            search, version history, backlinks, daily notes, templates, line ↔ todo links, next occurrences, sidebar counts,
                            board columns and calendar days, locked notes and their password
  TodEditor                 the note editor: Markdown ↔ TextKit 2 text, input rules, toolbars, autosave,
                            images/files, [[ link suggestions, linked-todo badges
  TodServices               local notifications for reminders, backup mirror, export/import file I/O, PDF,
                            Spotlight indexer, Apple Reminders mirror (EventKit), attachment storage, storage size,
                            the keys of locked notes in the keychain
  TodShared                 Foundation-only bits the extensions share with the app: deep links,
                            the App Group inbox, the widget snapshot
scripts/install-iphone.sh   build the Release app and install it on the iPhone
scripts/auto-refresh-iphone.sh  on | off | status | now: the Mac renews the iPhone app before its free
                            7-day signature runs out
scripts/install-mac.sh      build the Release app and install it in /Applications
docs/sync-checklist.md      the manual two-device checklist, and switching to the real folder
```

The iPhone app and its extensions share the App Group `group.<bundle id prefix>.tod` (`.dev` in Debug).
The Mac app has none on purpose (an ad-hoc signed app asking for a group container triggers a privacy
prompt), so widgets and the share extension are iPhone-only.
