# Manual sync checklist (PLAN.md 7.6)

Run this on your **real Mac and real iPhone** before trusting the app with real notes. Use the
**Dev** builds and a test folder (`iCloud Drive/Notebook Dev`) for every step, then switch to the
real folder (end of this page).

The automated tests already cover the logic: two simulated devices sharing one folder, merges,
tombstones, iCloud conflict copies, placeholders, mass-deletion guard, purge, index rebuild
(`swift test` in `Packages/NotebookKit`). This checklist covers what only real devices and real
iCloud Drive can show: timing, eviction, bookmarks, and the app UI around it.

**Setup.** Mac: run the Debug scheme from Xcode and pick `iCloud Drive/Notebook Dev`. iPhone: run
the Debug scheme on the phone from Xcode (so it is also "Tod Dev") and pick the same folder.
Keep both apps in the foreground unless a step says otherwise. "A" and "B" mean either device;
do each step in both directions where it says so.

Write the result next to each box (time it took, anything odd).

## 1. Create, edit, delete travel

- [ ] **Create on A, appears on B** (both directions). Add a todo on the Mac; watch the iPhone.
  Then a note on the iPhone; watch the Mac. Expected: appears within about a minute.
  Delay Mac → iPhone: ____ s. iPhone → Mac: ____ s.
- [ ] **Edit on A, changes on B.** Rename the todo, change its date, type into the note.
- [ ] **Delete on A, goes to Recently Deleted on B.** Then **Restore** on B; it comes back on A.
- [ ] **Delete Now** on A (Recently Deleted → swipe or right-click). Expected: gone from both
  devices' Recently Deleted; the file is gone from the folder (check in Finder).
- [ ] **Several at once** on A (iPhone: Select; Mac: ⌘-click): Restore two, then Delete two others.
  Expected: B shows the same after its next sync.

## 2. Offline, then online

- [ ] Put the iPhone in Airplane Mode. Add two todos and edit a note on it. Edit something
  *different* on the Mac. Turn Airplane Mode off and open the app. Expected: both sides' changes
  end up on both devices; nothing is duplicated.

## 3. Same note edited on both while offline (conflict)

- [ ] iPhone in Airplane Mode. Change the **same paragraph** of one note differently on each
  device (iPhone first, then the Mac, so the Mac's edit is newer). Turn Airplane Mode off and open
  the app on the iPhone. Expected:
  - The note shows the Mac's text.
  - A merge mark (orange ⤨) appears on the note's row, and "Changed on two devices at once" above
    the note.
  - **Show Versions** lists the iPhone's text as "Conflicting edit". **Restore This Version** brings
    it back; the replaced text then appears as "Before a restore".
  - After you open the history (or tap OK), the mark and banner are gone.

## 4. Different fields of one todo edited on both

- [ ] iPhone in Airplane Mode. Change a todo's **deadline** on the Mac and its **title** on the
  iPhone. Go online. Expected: both changes survive on both devices; no conflict mark (different
  fields merge cleanly).

## 5. Large attachment

- [ ] Not testable yet: attachments arrive in Phase 9. Instead: paste a very long note
  (≈ 20,000 words) on the Mac and check it arrives whole on the iPhone and typing stays smooth.

## 6. Reorder on both

- [ ] Drag-reorder Today on the Mac; at the same time reorder it differently on the iPhone (or
  offline on one). Expected: both devices settle on the same order within a sync or two; no todo is
  lost or duplicated.

## 7. iPhone "Optimise Storage" evicting files

- [ ] On the iPhone: Settings → [your name] → iCloud → iCloud Drive → turn on Optimise iPhone Storage
  (or in Files, long-press a note's file → Remove Download). Open the app. Expected: nothing
  disappears from the app; the sync menu may say "N file(s) still downloading from iCloud", and that
  count goes to zero.

## 8. Bookmark survives relaunch and the weekly reinstall

- [ ] Quit the app on both devices (swipe it away on iPhone) and reopen: no folder picker, data there.
- [ ] Reinstall the Dev app on the iPhone over itself (Run again from Xcode; for the real app later,
  `./scripts/install-iphone.sh`). Expected: no folder picker; data there.

## 9. Delete the local index and rebuild

- [ ] On one device: sync menu (cloud icon) → **Rebuild Index from Folder…** → Rebuild. Expected:
  the lists empty for a moment and come back complete; pins, tags, folders, completed todos intact.
  Version History of a note is still there (it is kept on the device, not in the folder).

## 10. Edit a file by hand

- [ ] On the Mac, open a note's file in TextEdit (sync menu → Show Folder in Finder → `notes/`),
  change a line and save. Expected: the app shows the change within a few seconds; the note's
  Version History has the text from before your edit.
- [ ] Drop a plain Markdown file (no front matter) into `notes/`. Expected: it appears as a new note
  titled by its first heading or line.

## 11. Safety rails

- [ ] **Wrong or unavailable folder.** Quit the Mac app, move `notebook.json` out of the test folder
  in Finder, start the app. Expected: a sync problem ("may be the wrong folder or not available"),
  and nothing deleted. Move the file back; Sync Now recovers. (Renaming or moving the folder itself
  is fine: the app follows it.)
- [ ] **Many records vanish.** (Optional; needs more than 20 records.) Move most files out of
  `todos/` in Finder. Expected: "N items are missing from the folder" with **Keep Them Here** /
  **Remove Them Here**. Keep → status says "Sync paused"; move the files back and choose Sync Now.

## 12. Search, archive, trash (one device is enough)

- [ ] Search finds a word inside a note's text, highlights it, and shows the matching line.
- [ ] `#tag` narrows to that tag; "two words" in quotes must appear together.
- [ ] Archive a note: it leaves All Notes / its folder / Pinned, shows under Notes → Archive, and is
  still found by search (labelled "Archived").
- [ ] On the Mac, ⌥⌘F puts the cursor in the search field; ⌘F inside a note still finds in the note.

## 13. Backup, export, import

- [ ] **Mac backup.** Settings ▸ Backup ▸ Choose Backup Folder… opens in Google Drive's My Drive
  (when Google Drive for desktop is installed). Pick it. Expected: `My Drive/Notebook Dev` appears
  with the same `notes/`, `todos/`, … and the status says "Backed up …". Edit a note: about 10 s
  later the copy has the change (and drive.google.com shows it shortly after).
- [ ] Quit Tod, delete a file inside the copy, start Tod. Expected: the file comes back
  within the hour or at once with Back Up Now.
- [ ] **Share As PDF** on a long note (iPhone and Mac): several pages, checkboxes shown as ☐ / ☑.
- [ ] **Export a Tidy Copy…** into a folder: titles as file names, folders as in the sidebar,
  projects with their todos. Open a note file in another Markdown app.
- [ ] **Import Markdown Files…** with a folder of your old notes (or an Obsidian vault). Expected:
  one new folder with the same subfolders; titles from the first heading or the file name; tags
  from front matter. On the other device the notes arrive like any new note.

## 14. Locked notes

Update Tod on both devices first: an older version stops syncing as soon as there is a password.

- [ ] Lock a note with an image on the Mac and choose a password. Expected: on the iPhone it shows as
  locked, opens with the same password, and shows its image. In Finder, its file in `notes/` has no
  readable text, and the image in `attachments/` ends in `.locked`.
- [ ] Edit it on the iPhone while it is open. Expected: the Mac has the change after unlocking.
- [ ] **iPhone lock.** Open the note, lock the iPhone, wait 15 seconds, unlock it. Expected: the note
  asks for the password again.
- [ ] **New password.** iPhone sync menu ▸ Locked Notes… ▸ Reset Password. Expected: after a sync the
  Mac opens the note with the new password only.
- [ ] **Forgotten password.** The same, with Forgot the Password? Expected: the device asks for Face ID,
  Touch ID or its passcode, and the new password then works on both devices.

---

## Switching to your real notebook

Do this once every box above is ticked (or its problem understood).

1. In iCloud Drive, create the real folder, e.g. `iCloud Drive/Notebook` (no "Dev" suffix).
2. **Mac:** `./scripts/install-mac.sh` — builds the Release app ("Tod"), installs it in
   `/Applications` and opens it. Pick `iCloud Drive/Notebook`. Optionally turn on **Open at login**
   in Settings, and set the quick-capture hotkey.
3. **iPhone:** `./scripts/install-iphone.sh` — installs the Release app ("Tod") next to
   "Tod Dev". Pick the same `Notebook` folder.
4. Bring your old notes in with **Import Markdown Files…** (export them as Markdown from your old
   app first). Anything you drop into the folder's `notes/` as `.md` also becomes a note.
5. On the Mac, turn on **Settings ▸ Backup** with a folder in Google Drive.
6. Keep the Dev apps for trying new builds; they can never open the real folder.
7. Keep your old notes app for a couple of weeks as a fallback (PLAN.md 13).
