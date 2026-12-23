# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

**Tod** is a personal notes + todo app for macOS and iOS 27 (Swift 6, SwiftUI, strict concurrency), synced through plain Markdown files in an iCloud Drive folder. It had another name until December 2026. `FormerName.swift` is the one place that knows it, to take over data from then (`FormerAppData`, `SyncEngine.prepareFolder`, old links); don't use it for anything new. The text in `Todo.nextOccurrenceID` keeps it for good, as record IDs come from it.

- `README.md`: the public overview: what the app does, how to build it. The full folder layout is in `docs/layout.md`.
- `docs/status.md`: state of every feature, what was tested and what was not, performance figures. Commits that change behaviour update its table.
- `PLAN.md`: product and technical plan. Code comments cite its sections ("PLAN.md 7.5"). Sections 6 (file formats) and 7 (sync) are the reference for the data; section 15 has the phases still to come. It is partly out of date: there is no `TodUI` module, and Markdown is parsed by hand-written code, not `swift-markdown`.

Hard constraint (PLAN.md 0): no paid Apple Developer Program, services or products. So no CloudKit, iCloud containers or push notifications.

## Git

When a session's work is finished, commit it directly to `main`, without asking and without a feature branch or pull request.

## Commands

Xcode is installed but not selected on this Mac, so `swift` and `xcodebuild` need `DEVELOPER_DIR`:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

Tests are all in the package (Swift Testing); the app target has none. Run them from `Packages/TodKit`:

```bash
swift test                                   # everything (~40 s)
swift test --skip PerformanceTests           # without the two performance suites (~10 s)
swift test --filter TodCoreTests        # one target
swift test --filter IndexStoreTests          # one suite, by type name (not its display name)
swift test --filter differentFieldsEditedOfflineBothSurvive   # one test
```

`swift test` prints one "Test run with …" summary per test target, so the last line covers only one of them; look for `✘` in the whole output. It also rewrites the tracked `Package.resolved` without the KeyboardShortcuts pin, which belongs to the app project; the next `xcodebuild` puts it back. Don't commit that change.

Build the app (Debug) from the repository root:

```bash
xcodegen generate      # after adding, moving or removing files under App/ or Extensions/, or editing project.yml
xcodebuild -project Tod.xcodeproj -scheme Tod -destination 'platform=macOS' -derivedDataPath build/DerivedData -quiet build
xcodebuild -project Tod.xcodeproj -scheme Tod -destination 'platform=iOS Simulator,name=iPhone 13' -derivedDataPath build/DerivedData -quiet build
```

`Tod.xcodeproj` is generated and not committed: change `project.yml` instead. The app target covers both platforms, so build both after touching `App/Shared`. There is no linter or formatter.

`scripts/install-mac.sh` and `scripts/install-iphone.sh` replace the **real** app the user keeps their notes in. They are not a way to try a change; use Debug builds for that. Debug is a separate app, "Tod Dev", with its own bundle ID, index, URL scheme (`tod-dev://`) and App Group, and it only accepts a sync folder whose name ends in "Dev" (`AppConfig` in `App/Shared/AppModel.swift`).

## Architecture

```
SwiftUI views ──@Query──▶ *Item projections ◀─┐
      │                                       │ project()
      └─ AppModel.perform/update ─▶ IndexStore (RecordEntry, SwiftData, main actor)
                                              ▲▼ LocalRecordStore
                                          SyncEngine (actor)
                                              ▲▼ FolderAccess
                                          sync folder: one file per record ◀── iCloud Drive
```

**The folder is the truth; the SwiftData index is a cache** that can be deleted and rebuilt from it. The UI never touches record files and never waits for sync.

### Package modules (`Packages/TodKit`)

`TodCore` is pure logic with no I/O; put new logic there first, where it is cheapest to test. `TodSync` and `TodEditor` depend only on Core. `TodData` joins Core, Sync and Shared. `TodServices` wraps system frameworks (notifications, EventKit, Spotlight, keychain, PDF). `TodShared` is Foundation-only and the only module the extensions link.

### Records and files

- Each type in `Records.swift` is a `TodRecord` that maps to a `RecordFile` (front matter + body). Decoding is tolerant, and unknown front-matter keys are kept in `extra`: files are also edited by hand, by other tools and by other versions of the app.
- File names are stable IDs. Deleting sets a `deleted` tombstone (this is Recently Deleted); files are removed 30 days later.
- Attachments are the exception to stable IDs as names: `attachments/<Folder>/<Note title>/<name>-<random>.<ext>` (`AttachmentPath`). Pictures of todos are in `attachments/Todos/<Project>/<Todo title>/`, a directory notes never use: unused files in it are deleted without waiting for locked notes to be readable (`AttachmentPath.isOfTodo`). The path is a hint from the day the file was added and never follows the note. In a locked note the file name must say nothing.
- Dates without a time are `LocalDate`/`PlanDate`, not `Date`, so they don't shift between time zones. Manual order is a `FractionalIndex` string, so a move rewrites one file.
- Some IDs are derived so that two devices making the same record agree: daily notes and the next occurrence of a repeating todo.
- `TodManifest.format` (`SyncEngine.swift`) goes up only when older versions would damage the data; they then refuse to sync.

### Editing data

- Change an existing record with `IndexStore.update(_:id:)`, or `AppModel.update`, which also shows errors. It re-reads the record and changes only what the closure touches. Saving a copy held by a view can overwrite a field another device has just changed.
- `IndexStore.save` is the one entry point for local edits and has consequences: it stamps `updated`, marks the record dirty, takes a history snapshot if one is due, rewrites the projection, keeps linked checklist lines and todos in step (`Linking.swift`), makes the next occurrence of a repeating todo (`Repeating.swift`), and calls `onLocalChange`, from which `AppModel` schedules sync, reminders, widgets and Spotlight. Changes arriving by sync skip the linking and repeating steps, because the other device already did them.
- Read and write note text with `readableText(of:)` and `setText(_:ofNote:)`, never through `body`: in a locked note that is ciphertext. Nothing derived from a locked note's text may reach the index, search, Spotlight, widgets, Shortcuts or the tidy export.
- A todo's `body` and a comment's `text` may end in picture lines. Read and write them through `PicturedText` (`Todo.notes`, `TodoComment.content`), so that text shown or edited is without them.
- Edits of several records go in `Operations.swift`. User actions with Undo and a toast are in `AppModel` and `TodoMoves.swift`; menus, drag and drop, the board and shortcuts all call the same ones.

### Index models (`Models.swift`)

- `RecordEntry` holds the content and sync state; `NoteItem`, `TodoItem` and the others are projections for queries. Never write to an `*Item`.
- Raise `IndexStore.projectionVersion` when what a projection derives changes, or existing indexes keep the old values.
- Reading a stored array of a record that was just removed crashes the app. So stored arrays stay internal to the module, and views read safe accessors such as `tagNames`.
- Delete object by object. `@Query` doesn't notice batch deletes.
- Sort items with `sorted(reading:by:)` or `sortedByOrder()`, not `sorted(by:)`: reading a stored value is slow, and a plain sort reads it again for every comparison.

### Sync

`SyncEngine.sync()` is one pass: resolve iCloud conflict copies, write dirty records, read changed files, drop records whose files are gone, purge old tombstones along with the attachments nothing else uses. If both sides changed, `RecordMerge` does a three-way merge against the last synced snapshot: per front-matter key, comments one by one, the body as a whole, with the losing side kept in version history. Store methods are compare-and-set, so an edit made during a pass is never lost. Files not downloaded yet count as pending, never as deleted, and a pass that would remove many records stops and asks. Two simulated devices sharing a folder (`TwoDeviceSyncTests`) are the place to test any change here.

### Editor (`TodEditor`)

TextKit 2 with one shared `EditorEngine` behind thin `UITextView`/`NSTextView` wrappers. Markdown ↔ `BlockDocument` (Core) ↔ attributed string (`DocumentMapping`). Read the comments at the top of `EditorAttributes.swift` and `EditorEngine` before changing it. The two rules that are easy to break:

- A paragraph's block style is stored on the character *before* it. Fonts, colours and list numbers are derived and never read back.
- During a key press the engine changes only attributes; characters change after it. Otherwise the iPhone keyboard's copy of the text goes stale and autocorrect replaces the wrong words.

The tests drive the real Mac text view; the iOS wrapper is only checked in the simulator.

### App

- `AppModel` is the one app-wide object: folder, sync triggers, reminders, integrations. It is split into `AppModel+*.swift` by feature.
- `ShellState` is the navigation state of one window. The Mac window (`MacShell`), the menu bar popup (`MenuBarContent`) and the iPhone (`PhoneShell`) each have their own and share the views in `App/Shared`. The Mac window opens todos in a dialog, the popup beside its list, the iPhone in a sheet, so check a change to a shared view in all three.
- The popup and quick capture are AppKit panels owned by `MacIntegration`, not SwiftUI scenes. The Mac app keeps running without a window.
- Extensions are iPhone-only and can't reach the index or the folder: they read `WidgetSnapshot` from the App Group and queue `SharedAction`s in `SharedInbox`, which the app applies when it next runs.
- Text built in code uses `String(localized:)`. Sentences with a count need their singular in `App/Shared/Localizable.xcstrings`.
