# Tod: UI/UX audit

Date: 22 December 2026 · Version: `main` at `8c80124` · Focus: Mac app first, then iPhone

I used every main screen of the Mac app and the iPhone app with made-up sample data, and looked up the cause in the code where I could. Nothing in the app was changed. Each finding has an ID and a checkbox so you can tick it off.

**Status, 22 December 2026:** all 55 findings are fixed and were checked in a separate copy of the app with made-up data, on the Mac and in the iPhone 13 simulator. The text below describes the app as it was before; line numbers in the links point to the old code. Worth knowing:

- **D1 and D24** were again checked with simulated clicks and keys only. Please try them once with your own mouse and keyboard.
- **D8:** Google Drive is now looked up in the background. The 16-second freeze itself was never seen again, so it could not be compared before and after.
- **D28:** the String Catalog only holds the sentences that count something. It is not a full translation base yet.
- **D44:** the database moves to its own folder the first time the new version starts. The move has tests, but was not run on your real data.
- **M9:** the + steps aside while you scroll down and returns when you scroll up or reach the end. When a long list is at the top, it still lies over the row in the corner.

**Verdict.** The base is good: quick add, the menu bar popup, the board, the Markdown editor and completing todos already feel finished. The main Mac window is the weak spot. Its todo dialog, its editing in the list, and its right-click and delete behaviour are worse than the same actions in your own menu bar popup. Bringing the window up to the popup's level is the biggest single improvement.

## How to read this

| Mark | Meaning |
|---|---|
| **P1** | Breaks a daily action or loses something you typed. Fix before anything else. |
| **P2** | Works, but clearly feels unfinished. Needed for production grade. |
| **P3** | Polish. |
| Size S / M / L | My guess at the size of the fix: a few lines / one or two views / a feature. |

**Counts:** Mac 9 × P1, 20 × P2, 15 × P3. iPhone 2 × P1, 6 × P2, 3 × P3.

## Fix these first

| # | Finding | Size |
|---|---|---|
| [D1](#d1) | Right-click on a todo opens the dialog instead of the menu | S |
| [D2](#d2) | Deleting in the main window gives no message and no Undo | S |
| [D9](#d9) | Quick capture throws away the description when you switch to Note | S |
| [D6](#d6) | Sync status is drawn on top of the sidebar rows | S |
| [D5](#d5) | ⌘F does nothing | S |
| [D8](#d8) | Opening Settings ▸ Sync & Backup froze the app for about 16 seconds | S |
| [D3](#d3) | The todo dialog looks broken | M |
| [D4](#d4) | The editor inside the list can't be read | M |
| [D7](#d7) | Calendar week view breaks titles letter by letter | S |
| [M1](#m1) | iPhone: the Search tab hides its search field | S |
| [M2](#m2) | iPhone: one swipe deletes a todo with no Undo | S |

---

# Mac

## P1: fix first

### D1
- [x] **Right-click on a todo opens the dialog instead of the context menu** · P1 · S

**Steps:** main window ▸ Today ▸ right-click a todo's title.
**Happens:** the todo dialog opens and no menu appears. Control-click shows the menu correctly. So does right-clicking the checkbox column, a note, a folder, or a todo in the menu bar popup.
**Why it matters:** right-click is the main way to reach actions on a Mac, so scheduling, priority and move are effectively hidden.
**Likely cause:** `OpensOnClick` adds a `simultaneousGesture(TapGesture())` to the row, and it also reacts to the right button. Rows without it work. It arrived with commit `b57704e`. See [TodoListContent.swift:494](../App/Shared/Todos/TodoListContent.swift#L494).
**Fix:** open the dialog only for the left button, for example by using the list's own `primaryAction` or by checking the event.
**Please confirm with your own mouse.** I tested with simulated clicks. It happened every time, but simulated input is not quite the same as a real mouse.

### D2
- [x] **Deleting in the main window is silent and can't be undone** · P1 · S

**Steps:** main window ▸ delete a todo or note from a menu, or press Delete Todo in the dialog.
**Happens:** the item disappears. No message, and Edit ▸ Undo stays disabled. The only way back is to find it in Recently Deleted. The popup does show "Deleted … Undo", though ⌘Z doesn't work there either.
**Cause:** [AppModel.swift:511](../App/Shared/AppModel.swift#L511) sets `deletionToast`, but only [MenuBarContent.swift:317](../App/macOS/MenuBarContent.swift#L317) shows it, and nothing registers with the undo manager. Completing a todo already does both correctly.
**Fix:** show the same message in the main window and register the delete for ⌘Z, as `complete` does at [AppModel.swift:474](../App/Shared/AppModel.swift#L474).

![Left: main window after a delete, no message. Right: the popup shows an Undo message.](ux-audit/delete-window-vs-popup.png)

### D3
- [x] **The todo dialog looks broken** · P1 · M

**Happens:** placeholder words turn into labels. You see "Title", "Notes" and "Subtask / Subtask / Subtask" on the left, with your own text pushed to the right edge. On a finished subtask the word "Subtask" is crossed out, not your text. "Add tag" looks like a label because its field is invisible. A long title stays on one line and is cut off.
**Why it matters:** this is the screen you open most, and it reads like an unfinished form.
**Cause:** `DraftText` uses the prompt as a form label unless labels are hidden ([Fields.swift:27](../App/Shared/Components/Fields.swift#L27)), and the dialog leaves them on ([TodoDetailView.swift:157](../App/Shared/Todos/TodoDetailView.swift#L157)).
**Fix:** use the popup's compact layout in the dialog. It already has left-aligned text and all fields as chips, and you get one design to maintain. Let the title wrap as well: it is a single-line field in the dialog, the popup and on the iPhone ([TodoDetailView.swift:122](../App/Shared/Todos/TodoDetailView.swift#L122)).

![Left: the dialog. Right: the same todo in the menu bar popup.](ux-audit/todo-dialog-vs-popup.png)

### D4
- [x] **The editor inside the list can't be read** · P1 · M

**Steps:** select a todo and press Return.
**Happens:** the chips are violet on a violet row (measured contrast 1.6:1; readable text needs 4.5:1), and the title sits on a black box.
**Also:** clicking opens the dialog while Return opens this second, different editor for the same todo.
**Where:** `TodoInlineEditor`, [TodoDetailView.swift:470](../App/Shared/Todos/TodoDetailView.swift#L470).
**Fix:** simplest is to let Return open the dialog too and remove this editor. If you want to keep it, draw it as a neutral card instead of on the selection colour.

![Editing a todo inside the list](ux-audit/inline-editor.png)

### D5
- [x] **⌘F does nothing** · P1 · S

**Happens:** no reaction in a note or in a list. The Edit menu has no Find entry. Only ⌥⌘F reaches the search field.
**Why it matters:** ⌘F is one of the first shortcuts anyone tries in a notes app.
**Cause:** the editor has its find bar switched on ([PlatformEditor+macOS.swift:365](../Packages/NotebookKit/Sources/NotebookEditor/PlatformEditor+macOS.swift#L365)), but no menu command opens it. A comment in [Commands.swift](../App/Shared/Navigation/Commands.swift) assumes Edit ▸ Find exists.
**Fix:** add Edit ▸ Find (⌘F, ⌘G, ⇧⌘G, Replace) for notes, and let ⌘F focus the search field when no note is being edited. Add the standard Spelling and Substitutions menus at the same time.

### D6
- [x] **Sync status is drawn on top of the sidebar rows** · P1 · S

**Happens:** "Synced 20:10" overlaps whatever row is at the bottom of the sidebar, so neither can be read. Visible on every screen, light and dark.
**Cause:** the bottom inset has no background: [MacShell.swift:22](../App/macOS/MacShell.swift#L22).
**Fix:** give it a bar background and a divider, or move the status to the toolbar and only show text when something needs attention.

![Left: the selected Inbox row lost its icon (D20). Right: sync status over the Work row (D6).](ux-audit/sidebar.png)

### D7
- [x] **Calendar week view breaks titles letter by letter** · P1 · S

**Happens:** at the default window size, a todo with a time shows as "De / nti / s…" or "Lu / nc / h…", because the time takes most of the width. In the month view, titles are cut to about six characters while the No Date tray is open. On a wide window both are fine.
**Where:** [MacCalendar.swift:376](../App/macOS/MacCalendar.swift#L376).
**Fix:** in narrow columns put the time on its own line above the title, and never break inside a word. Close the No Date tray by default when space is tight.

![Week view at the default window size](ux-audit/calendar-week.png)

### D8
- [x] **Settings ▸ Sync & Backup froze the app for about 16 seconds** · P1 · S

**Happens:** the first time I opened this tab, the whole app stopped responding. Later openings took about half a second. I saw the long freeze once.
**Likely cause (not measured during the freeze):** the view reads the Google Drive folder on the main thread while it is being created: [MacSettings.swift:114](../App/macOS/MacSettings.swift#L114) and [FolderMirror.swift:260](../Packages/NotebookKit/Sources/NotebookServices/FolderMirror.swift#L260). A cloud folder can take seconds to answer.
**Fix:** look it up in the background, only when the folder picker is about to open.

### D9
- [x] **Quick capture throws away the description** · P1 · S

**Steps:** quick capture ▸ type a todo and a description ▸ press Tab to switch to Note ▸ Return.
**Happens:** the note is saved with the title only. The description is lost without a word.
**Cause:** the note case ignores `state.notes`: [QuickCapture.swift:167](../App/macOS/QuickCapture.swift#L167).
**Fix:** save the description as the note's text, and show a text field for notes too. Right now a captured note can only have a title.

## P2: needed for production grade

### Todo dialog and lists

### D10
- [x] **The dialog hides most of the todo** · P2 · M

- The content is about twice the height of the dialog, so comments and tags need two scrolls.
- The checkbox is always a grey circle. It doesn't show priority or "in progress", though the list does.
- Delete Todo has the same violet style as Version History. It should be red and set apart.
- Links in the notes can't be clicked.
- The icons in the lower part have different widths, so their labels don't line up.

The popup layout from D3 solves the length and the alignment. The checkbox and the links need their own fix, because the popup has the same two problems.

### D11
- [x] **The Delete key does nothing** · P2 · S

Selecting a todo or note and pressing Delete has no effect, and Edit ▸ Delete stays disabled. No list has an `onDeleteCommand`, and the Todo menu has no Delete. Fix together with D2 so the delete can be undone.

### D12
- [x] **You can't act on several items at once** · P2 · L

There is no multiple selection in lists. Rescheduling five overdue todos means opening each one. Add ⇧-click and ⌘-click selection, with complete, schedule, move, tag and delete for the whole selection.

### D13
- [x] **Today doesn't separate what is overdue** · P2 · M

The main window shows one flat list with no date. The popup already groups Overdue, Today and Tomorrow. Use the same groups here, show today's date in the header, and add "Move all to today" on the Overdue group.

### D14
- [x] **A planned day that has passed isn't shown** · P2 · S

A todo planned for 20 December shows no date in the list on 22 December, and the board labels it "Today". You can't see that it has been waiting. Cause: only future days are shown, [TodoListContent.swift:589](../App/Shared/Todos/TodoListContent.swift#L589) and line 583. Show "since 20 Dec".

### D15
- [x] **The context menu is thin** · P2 · S

- Move to Project doesn't tick the current project.
- Open, Duplicate, Tags and "Pick a date…" are missing.
- Keyboard shortcuts aren't shown, so nobody learns them.

### D16
- [x] **A new todo can vanish as you add it** · P2 · S

Adding "Call Anna tomorrow" while in Today creates the todo, but the list doesn't change and nothing tells you where it went. Show "Added to Upcoming · Show".

### Projects and Logbook

### D17
- [x] **A project can never be finished** · P2 · M

The menu offers only Rename, Move to Area and Delete ([LibrarySections.swift:330](../App/Shared/Navigation/LibrarySections.swift#L330)). The project record already stores a status and a completion date ([Records.swift:301](../Packages/NotebookKit/Sources/NotebookCore/Records/Records.swift#L301)), so only the UI is missing. Add Complete Project and Archive Project, and list completed projects in the Logbook.

### D18
- [x] **The project page wastes its top area** · P2 · S

The title appears twice, there is no progress, and an overdue project deadline is shown only on this page. The iPhone board already has a compact header with "4 of 13 done". Use that everywhere and turn overdue deadlines red in the sidebar.

### D19
- [x] **The Logbook has no dates** · P2 · S

It is one long list with no grouping, and cancelled todos look almost the same as done ones. Group by Today, Yesterday and month, and show cancelled ones in grey.

### Sidebar, window and menus

### D20
- [x] **Icons disappear on the selected sidebar row** · P2 · S

Violet icons on the violet selection can't be seen at all (contrast 1.0:1). This affects Inbox and the project rings; see the picture under D6. Date and pin on a selected note are also weak. Use white on the selection.

### D21
- [x] **The window can become too small to use** · P2 · M

It can shrink to roughly 500 × 150 points. At 600 points wide the note column is about 85 points and breaks words into pieces. Set a minimum of about 800 × 500, and let the sidebar and then the list collapse before the note gets crushed.

![The window at 600 points wide](ux-audit/narrow-window.png)

### D22
- [x] **The menu bar has leftovers** · P2 · S

- There are two Format menus and the first is empty ([Commands.swift:53](../App/Shared/Navigation/Commands.swift#L53)).
- Help ▸ Tod Help has no content behind it.
- Entries in the Go menu stay enabled before a folder is chosen.

### D23
- [x] **The Tags popover puts its Done button in the main window** · P2 · S

Opening Tags on a note adds a "Done" button to the window's toolbar, far from the popover, and leaves the popover mostly empty. Cause: `TagsEditorSheet` uses a navigation stack and toolbar inside a popover, [NoteEditorView.swift:277](../App/Shared/Notes/NoteEditorView.swift#L277). On the Mac show just the tag field. It doesn't need a Done button.

![Done in the toolbar, away from its popover](ux-audit/tags-popover.png)

### Notes and search

### D24
- [x] **Search is a dead end for the keyboard** · P2 · M

- From the search field, ↓ and Return didn't move into the results (tested with simulated keys, so please check).
- The sidebar keeps highlighting the old list while you see results from everywhere.
- The right half stays an empty "No Selection". Show the first result there.

### D25
- [x] **Large empty panes** · P2 · M

All Notes and tag lists open with "Select a note" filling most of the window, even for tags that have no notes. Reopen the last note, or select the first one. Hide the pane when the list has no notes. Rows in a tag list also lack the project and subtask count that other lists show.

### D26
- [x] **Empty "Untitled" notes pile up** · P2 · S

Press ⌘N, change your mind, and an empty note stays in the list and in ⌘K. Discard a note that has no title and no text when you leave it.

### D27
- [x] **Web addresses in notes stay plain text** · P2 · M

They get no link colour and can't be opened. Detect them automatically and open them with ⌘-click.

### Wording

### D28
- [x] **"todo(s)", "note(s)", "day(s)"** · P2 · M

This looks unfinished and is easy to spot in delete questions. It is in [AppModel.swift:288](../App/Shared/AppModel.swift#L288), [LibrarySections.swift:223](../App/Shared/Navigation/LibrarySections.swift#L223) (also 343 and 401), `ContentListView.swift:164` and `183`, `NoteLinkingViews.swift:33` and `268`, `SyncStatusView.swift:22`, `25` and `140`, `FilterViews.swift:140`, and `AppModel+Files.swift:126`. The String Catalog promised in PLAN.md 4.3 handles plurals properly.

### D29
- [x] **Quick capture hints are cut off** · P2 · S

The hint line always ends in "#tag…", so nobody finds out that `@project` works. Tab changes the type, where most people expect it to move to Description. Shorten the hint, and use ⌘1 and ⌘2 for the type.

![Quick capture](ux-audit/quick-capture.png)

## P3: polish

- [x] **D30** Archive, Templates and any list without pinned notes start with an empty header and a line. Cause: a section titled `""`, [NoteListContent.swift:37](../App/Shared/Notes/NoteListContent.swift#L37).
- [x] **D31** Someday and Archive share the same box icon ([LibrarySections.swift:35](../App/Shared/Navigation/LibrarySections.swift#L35) and line 156).
- [x] **D32** Chips repeat what the list already says: "Someday" in Someday, "Tomorrow" under the Tomorrow header, "Today 17:00" in Today, a tag's own name in its tag list. Show only what is new, such as "17:00".
- [x] **D33** Sidebar tags can't be collapsed and push Recently Deleted to the very bottom. Let sections collapse and show the most used tags first.
- [x] **D34** Project names are cut at the default sidebar width ("Move to the ne…"). Add a tooltip or let the name use two lines.
- [x] **D35** On a very wide window the list stretches, so the bell and note icons end up about 1600 points from the title. Limit the list's width.
- [x] **D36** On a wide window with always-visible scroll bars, the note's title sits about 9 points to the right of its text.
- [x] **D37** Note dates are vague ("last week", "2 weeks ago"). Use a real date after a few days.
- [x] **D38** Note previews join lines without a separator ("Boxes Tape Labels Blankets"), and templates show raw `{{title}}`.
- [x] **D39** The explanation at the top of Version History is one bold line that gets cut off.
- [x] **D40** Change Folder… is only in the sync status menu. Put it in Settings ▸ Sync & Backup, and move Rebuild Index there under Advanced.
- [x] **D41** Quick add doesn't understand "at 5" or "12/1". It also reads a date in "Buy Saturday newspaper". You can dismiss the chip, so this is minor.
- [x] **D42** The first-run screen still says "Choose your notebook folder" after the rename to Tod ([RootView.swift:101](../App/Shared/RootView.swift#L101)), and only explains the folder, not what the app does.
- [x] **D43** Small visual slips: the Reminders settings tab scrolls for no reason, Storage says "Zero kB", the New Filter form shows "Name" twice, the focused New todo field has an off-colour box, and board cards have an empty gap above the chips.
- [x] **D44** The database files sit loose in `~/Library/Application Support/` as `Index.store`. Put them in a folder of the app's own.

---

# iPhone

![Search without a field · violet Delete · New item in Notes opens as Todo · title cut off](ux-audit/iphone.png)

## P1

### M1
- [x] **The Search tab hides its search field** · P1 · S

You see tips and tags, but no field until you pull the list down. Tapping the tab again doesn't bring it up. Keep the field always visible and put the cursor in it when the tab opens: [PhoneShell.swift:145](../App/iOS/PhoneShell.swift#L145).

### M2
- [x] **One long swipe deletes a todo with no Undo** · P1 · S

A full swipe to the left deletes at once, with no message. It is easy to do while scrolling. Turn off the full swipe for Delete or make When the first action, and show the Undo message from D2: [TodoListContent.swift:315](../App/Shared/Todos/TodoListContent.swift#L315).

## P2

- [x] **M3 · The swipe Delete button is violet, not red** · S. The app's tint overrides the warning colour. Set `.tint(.red)`.
- [x] **M4 · The + button in Notes creates a todo** · S. It should start on Note when you are in the Notes tab: [PhoneShell.swift:186](../App/iOS/PhoneShell.swift#L186).
- [x] **M5 · Notification permission comes too early** · S. iOS asks right after the folder is chosen, with no reason given. If you decline, reminders stay silent. Ask when the first reminder is set: [ReminderNotifications.swift:65](../Packages/NotebookKit/Sources/NotebookServices/ReminderNotifications.swift#L65).
- [x] **M6 · Todo details** · S. The title is cut to one line, links in the notes can't be tapped, and the checkbox doesn't show priority or progress.
- [x] **M7 · Formatting bar while typing** · M. With a hardware keyboard it covers the tab bar. With the on-screen keyboard the line you type touches the bar, and there is no visible way to close the keyboard.
- [x] **M8 · The project page header fills more than half the first screen** · S. It repeats the title and shows no progress. Use the compact header from the board and calendar.

## P3

- [x] **M9** The + button covers row text and counts. Today has both this button and a New todo field, and one is enough. Overdue todos aren't grouped here either (D13).
- [x] **M10** Note dates are too dim in dark mode (contrast 2.3:1, should be 4.5:1).
- [x] **M11** The view title is on the left in the board and centred in the calendar, and the board shows its column name twice.

---

# What already works well

Keep these as they are, and use them as the model for the rest:

- **Quick add.** Dates, priority, tags and projects turn into chips while you type.
- **Completing a todo.** The short delay, message, Undo and ⌘Z are what deleting should copy.
- **The menu bar popup.** Its grouped list and its todo layout are the best parts of the app.
- **The Markdown editor.** Lists, shortcuts, `[[` suggestions and Make Todo from Line work well.
- **Daily note** with that day's todos, the **command palette**, **View Options**, and the **board** on a wide window.
- **Light mode** is clean, and rows on the iPhone have good VoiceOver labels.

# Ideas beyond the fixes

1. **One todo view everywhere.** The same layout in the dialog, the popup and on the iPhone. This resolves D3, D4, D10 and M6 together.
2. **Undo for every destructive action**, with the same message in the same place.
3. **A morning routine in Today:** overdue on top, "Move all to today", and today's note beside it.
4. **A window that adapts:** three columns when wide, two when medium, one when narrow.
5. **A better first run:** one sentence on what Tod is, then a small sample project and note that show the quick add syntax.
6. **A keyboard shortcuts window** (⌘/), plus shortcuts shown in every menu.
7. **Pick up where you left off:** reopen the last list and note at launch.

# Suggested order

1. **Quick wins:** D1, D2 with D11, D5, D6, D8, D9, M1, M2, M3, M4. Mostly small, and you feel them every day.
2. **The todo view:** D3, D4, D10, M6 as one piece of work.
3. **Today, projects and Logbook:** D13, D14, D16 to D19.
4. **Layout:** D7, D20, D21, D23, D25.
5. **Words, menus and polish:** D22, D28, then P3.
6. **Multiple selection (D12)** last. It is the largest feature and works best on top of solid undo.

# How this was tested

- I ran a separate copy of the app with its own name, data folder and made-up content. Your real notes were not opened.
- On the Mac, clicks and keys were simulated inside that copy. D1 and D24 are the findings where a real mouse or keyboard could behave differently.
- On the iPhone I used the iPhone 13 simulator, in dark mode.
- I checked window sizes from 600 to 1900 points wide, in light and dark.

**Not tested:** drag and drop, VoiceOver, the global shortcut, Open at Login, real notifications, Apple Reminders sync, running a backup, import and export, sync conflicts, widgets, the share extension, a second display, a real iPhone, iPhone light mode and large text, creating a note from a template, and backlinks.
