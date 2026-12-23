import NotebookCore
import NotebookData
import NotebookEditor
import SwiftData
import SwiftUI

/// One thing the palette can open or do.
struct PaletteEntry: Identifiable {
    enum Section: Int, CaseIterable {
        case commands, lists, notes, todos

        var title: LocalizedStringKey {
            switch self {
            case .commands: "Commands"
            case .lists: "Go To"
            case .notes: "Notes"
            case .todos: "Todos"
            }
        }
    }

    let id: String
    var section: Section
    var title: String
    var detail = ""
    var symbol: String
    var keywords = ""
    /// The keys that do the same without the palette.
    var shortcut = ""
    var run: @MainActor () -> Void
}

/// ⌘K: type a few letters to open any note, list, project, tag or todo, or to run a command.
/// Arrows choose, Return runs, Escape closes. Before anything is typed it shows recent notes and common commands.
struct CommandPalette: View {
    /// The note editor that was in use, for the formatting commands.
    let editor: EditorController?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    @State private var text = ""
    @State private var chosen = 0
    /// Read once when the palette opens, so typing only scores titles.
    @State private var entries: [PaletteEntry] = []
    @State private var shown: [PaletteEntry] = []
    @FocusState private var focused: Bool
    @State private var previous = Previous()

    /// What had the keyboard before the palette.
    private final class Previous { weak var responder: NSResponder? }

    private static let limitPerSection = 8

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Open a note or list, or run a command", text: $text)
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .focused($focused)
                    .onSubmit(run)
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .accessibilityHint(Text("Use the up and down arrows to choose, and Return to open"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider()
            if shown.isEmpty {
                Text("Nothing matches “\(text)”")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            } else {
                results
            }
        }
        .frame(width: 580)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.3), radius: 24, y: 10)
        .onExitCommand {
            close()
            // Back to where you were typing.
            if let view = previous.responder as? NSView, let window = view.window { window.makeFirstResponder(view) }
        }
        .task { await load() }
        .task { await takeKeyboard() }
        .onChange(of: text) { search() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Command palette"))
        .accessibilityAddTraits(.isModal)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, entry in
                        if i == 0 || shown[i - 1].section != entry.section {
                            Text(entry.section.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, i == 0 ? 2 : 8)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(entry, selected: i == chosen)
                            .id(entry.id)
                            .onTapGesture {
                                chosen = i
                                run()
                            }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: chosen) { _, i in
                if shown.indices.contains(i) { proxy.scrollTo(shown[i].id) }
            }
        }
    }

    private func row(_ entry: PaletteEntry, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.symbol)
                .frame(width: 20)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
            Text(entry.title).lineLimit(1)
            if !entry.detail.isEmpty {
                Text(entry.detail).font(.callout).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !entry.shortcut.isEmpty {
                Text(entry.shortcut).font(.callout).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(selected ? model.appearance.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            close()
            entry.run()
        }
    }

    /// Moves the keyboard here. SwiftUI alone doesn't take it from the note editor (an AppKit view), and what
    /// you type would then end up in the note.
    private func takeKeyboard() async {
        let window = NSApp.keyWindow
        previous.responder = window?.firstResponder
        for _ in 0..<20 {
            window?.makeFirstResponder(nil)
            focused = false
            await Task.yield()
            focused = true
            try? await Task.sleep(for: .milliseconds(20))
            if Task.isCancelled { return }
            // The field editor of the search field; the note editor is a text view of its own.
            if let text = window?.firstResponder as? NSText, text.isFieldEditor { return }
        }
    }

    // MARK: Choosing

    private func move(_ step: Int) -> KeyPress.Result {
        guard !shown.isEmpty else { return .handled }
        chosen = (chosen + step + shown.count) % shown.count
        // The focus stays in the text field, so say what the arrows landed on.
        AccessibilityNotification.Announcement(shown[chosen].title).post()
        return .handled
    }

    private func run() {
        guard shown.indices.contains(chosen) else { return }
        let entry = shown[chosen]
        close()
        // After the palette is gone, so a prompt or a focused field it leads to keeps the keyboard.
        Task { @MainActor in entry.run() }
    }

    private func close() { shell.isPaletteShown = false }

    private func search() {
        chosen = 0
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            let recent = entries.filter { $0.section == .notes }.prefix(6)
            let common = entries.filter { $0.section == .commands }.prefix(7)
            shown = Array(recent) + Array(common)
            return
        }
        let scored = entries.enumerated().compactMap { i, e in
            PaletteMatch.score(query, title: e.title, keywords: e.keywords).map { (score: $0, index: i, entry: e) }
        }
        let groups = Dictionary(grouping: scored, by: \.entry.section).values.map { group in
            group.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }.prefix(Self.limitPerSection)
        }
        // The kind with the best match comes first.
        shown = groups.sorted {
            let a = $0.first!, b = $1.first!
            return a.score != b.score ? a.score > b.score : a.entry.section.rawValue < b.entry.section.rawValue
        }.flatMap { $0.map(\.entry) }
    }

    // MARK: What there is

    private func command(_ id: String, _ title: String, _ symbol: String, _ keywords: String = "", shortcut: String = "",
                         run: @escaping @MainActor () -> Void) -> PaletteEntry {
        PaletteEntry(id: "command:" + id, section: .commands, title: title, symbol: symbol, keywords: keywords, shortcut: shortcut, run: run)
    }

    private var commands: [PaletteEntry] {
        let model = model, shell = shell, prompts = prompts, openSettings = openSettings, openWindow = openWindow, undoManager = undoManager, editor = editor
        var out: [PaletteEntry] = []
        // What is open comes first: its commands are the likeliest.
        switch shell.currentTodo.map(DetailItem.todo) ?? shell.detail {
        case .todo(let id)?:
            if let todo = try? model.store.record(Todo.self, id: id) {
                let open = todo.status.isOpen
                let working = todo.status == .inProgress
                out += [
                    command("complete", open ? String(localized: "Complete Todo") : String(localized: "Reopen Todo"), "checkmark.circle", "done finish", shortcut: "⌘↩") {
                        model.toggleDone(id, undoManager: undoManager)
                    },
                    command("inprogress", working ? String(localized: "Mark Todo as To Do") : String(localized: "Mark Todo as In Progress"),
                            working ? "circle" : "circle.lefthalf.filled", "status start working doing", shortcut: working ? "" : "⌥⌘P") {
                        model.setStatus(id, working ? .todo : .inProgress, undoManager: undoManager)
                    },
                    command("today", String(localized: "Start Todo Today"), "star", "schedule when", shortcut: "⌘T") { model.schedule([id], .today, undoManager: undoManager) },
                    command("tomorrow", String(localized: "Start Todo Tomorrow"), "sunrise", "schedule when", shortcut: "⌥⌘T") { model.schedule([id], .tomorrow, undoManager: undoManager) },
                    command("nextweek", String(localized: "Start Todo Next Week"), "calendar.badge.clock", "schedule when") { model.schedule([id], .nextWeek, undoManager: undoManager) },
                    command("someday", String(localized: "Move Todo to Someday"), SmartList.someday.systemImage, "schedule later", shortcut: "⌥⌘S") { model.schedule([id], .someday, undoManager: undoManager) },
                    command("cleardate", String(localized: "Clear Todo’s Date"), "xmark.circle", "schedule when") { model.schedule([id], .clear, undoManager: undoManager) },
                ]
                out += Priority.allCases.reversed().map { p in
                    command("priority-\(p.rawValue)", String(localized: "Set \(p.title)"), "exclamationmark", "todo important") {
                        model.edit([id], String(localized: "Change Priority"), undoManager) { $0.priority = p }
                    }
                }
                out.append(command("duplicatetodo", String(localized: "Duplicate Todo"), "plus.square.on.square", "copy", shortcut: "⌘D") {
                    model.duplicateTodo(id, shell: shell, undoManager: undoManager)
                })
                out.append(command("deletetodo", String(localized: "Delete Todo"), "trash", "remove", shortcut: "⌘⌫") {
                    shell.close([.todo(id)])
                    model.trashTodo(id, undoManager: undoManager)
                })
            }
        case .note(let id)?:
            if let note = try? model.store.record(Note.self, id: id) {
                if let editor {
                    out.append(command("viewonly", editor.isEditable ? String(localized: "View Only") : String(localized: "Edit Note"), editor.isEditable ? "eye" : "pencil",
                                       "read reading mode edit protect", shortcut: "⇧⌘E") { editor.isEditable.toggle() })
                }
                if note.isLocked {
                    if model.store.vault.isOpen {
                        out.append(command("locknow", String(localized: "Lock Now"), "lock", "password close") { model.closeLockedNotes() })
                    }
                    out.append(command("removelock", String(localized: "Remove Lock"), "lock.slash", "password unlock") { model.removeLocks([id], shell: shell) })
                } else if note.template == nil {
                    out.append(command("lock", String(localized: "Lock Note"), "lock", "password encrypt protect secret") { model.lockNotes([id], shell: shell) })
                }
                out += [
                    command("pin", note.pinned ? String(localized: "Unpin Note") : String(localized: "Pin Note"), "pin") {
                        model.update(Note.self, id: id) { $0.pinned.toggle() }
                    },
                    command("archive", note.archived ? String(localized: "Unarchive Note") : String(localized: "Archive Note"), "archivebox") {
                        model.setArchived(id, !note.archived)
                    },
                    command("deletenote", String(localized: "Delete Note"), "trash", "remove") {
                        shell.close([.note(id)])
                        model.trashNote(id, undoManager: undoManager)
                    },
                ]
            }
        case nil: break
        }
        if let editor, editor.isEditable, case .note? = shell.detail {
            func format(_ id: String, _ title: String, _ symbol: String, shortcut: String = "", _ run: @escaping @MainActor (EditorController) -> Void) -> PaletteEntry {
                command("format-" + id, title, symbol, "format style", shortcut: shortcut) {
                    editor.focus()
                    run(editor)
                }
            }
            out += [
                format("title", String(localized: "Format as Title"), "textformat.size.larger", shortcut: "⌥⌘1") { $0.setBlock(.heading(1)) },
                format("heading", String(localized: "Format as Heading"), "textformat.size", shortcut: "⌥⌘2") { $0.setBlock(.heading(2)) },
                format("subheading", String(localized: "Format as Subheading"), "textformat.size.smaller", shortcut: "⌥⌘3") { $0.setBlock(.heading(3)) },
                format("body", String(localized: "Format as Body"), "text.alignleft", shortcut: "⌥⌘0") { $0.setBlock(.paragraph) },
                format("checklist", String(localized: "Format as Checklist"), "checklist", shortcut: "⇧⌘L") { $0.setBlock(.checklist(checked: false)) },
                format("bullets", String(localized: "Format as Bulleted List"), "list.bullet", shortcut: "⇧⌘7") { $0.setBlock(.bullet) },
                format("numbers", String(localized: "Format as Numbered List"), "list.number", shortcut: "⇧⌘9") { $0.setBlock(.numbered) },
                format("quote", String(localized: "Format as Quote"), "text.quote") { $0.setBlock(.quote) },
                format("code", String(localized: "Format as Code Block"), "curlybraces") { $0.setBlock(.code(language: "")) },
                format("divider", String(localized: "Insert Divider"), "minus") { $0.insertDivider() },
                format("file", String(localized: "Insert Image or File…"), "paperclip") { $0.chooseFiles() },
                format("link", String(localized: "Link to Note"), "link.badge.plus") { $0.startNoteLink() },
                format("maketodo", String(localized: "Make Todo from Line"), "checklist") { $0.makeTodoFromLine() },
            ]
        }
        // The other ways to look at the list on screen.
        var layouts: [PaletteEntry] = []
        if let list = shell.visibleList, list.layouts.count > 1 {
            for (i, layout) in TodoViewOptions.Layout.allCases.enumerated() where list.layouts.contains(layout) && model.views[list].layout != layout {
                layouts.append(command("layout-\(layout.rawValue)", String(localized: layout.commandTitle), layout.symbol, "view layout kanban columns month week",
                                       shortcut: "⌃⌘\(i + 1)") {
                    shell.searchText = ""
                    model.views[list].layout = layout
                })
            }
        }
        // Reads best right after opening the palette: making things, then going places.
        let creating = [
            command("newnote", String(localized: "New Note"), "square.and.pencil", "create add", shortcut: "⌘N") { shell.newNote(model) },
            command("newtodo", String(localized: "New Todo"), "plus.circle", "create add task", shortcut: "⇧⌘N") { shell.newTodo() },
            command("daily", String(localized: "Today’s Note"), "calendar.day.timeline.left", "daily journal", shortcut: "⇧⌘D") { model.openDailyNote(shell: shell) },
            command("newproject", String(localized: "New Project…"), "folder", "create add") { prompts.newProject(model, shell) },
            command("newarea", String(localized: "New Area…"), "square.grid.2x2", "create add") { prompts.newArea(model) },
            command("newfilter", String(localized: "New Filter…"), "line.3.horizontal.decrease.circle", "create add saved view") { prompts.newFilter(model) },
            command("newfolder", String(localized: "New Folder…"), "folder.badge.plus", "create add") {
                prompts.name = NamePrompt(title: "New Folder", confirm: "Create") { model.createFolder(named: $0, parent: nil) }
            },
        ]
        let other = [
            command("search", String(localized: "Search Notes and Todos"), "magnifyingglass", "find", shortcut: "⌥⌘F") { shell.focusSearch += 1 },
            command("sync", String(localized: "Sync Now"), "arrow.triangle.2.circlepath", "refresh icloud", shortcut: "⇧⌘R") { Task { await model.syncNow() } },
            command("light", String(localized: "Use Light Appearance"), "sun.max", "theme mode") { model.appearance.scheme = .light },
            command("dark", String(localized: "Use Dark Appearance"), "moon", "theme mode night") { model.appearance.scheme = .dark },
            command("auto", String(localized: "Use Automatic Appearance"), "circle.lefthalf.filled", "theme mode light dark system") { model.appearance.scheme = .system },
            command("bigger", String(localized: "Bigger Note Text"), "textformat.size.larger", "font zoom", shortcut: "⌘+") { model.appearance.textSizeStep += 1 },
            command("smaller", String(localized: "Smaller Note Text"), "textformat.size.smaller", "font zoom", shortcut: "⌘-") { model.appearance.textSizeStep -= 1 },
            command("import", String(localized: "Import Markdown Files…"), "square.and.arrow.down.on.square", shortcut: "⇧⌘I") { model.requestImport() },
            command("export", String(localized: "Export a Tidy Copy…"), "square.and.arrow.up.on.square") { model.requestTidyExport() },
            command("settings", String(localized: "Settings…"), "gearshape", "preferences options accent font", shortcut: "⌘,") { openSettings() },
            command("shortcuts", String(localized: "Keyboard Shortcuts and Quick Add"), "keyboard", "help keys syntax", shortcut: "⌘/") { openWindow(id: HelpWindow.id) },
        ]
        out = out.isEmpty ? creating : Array(out.prefix(2)) + creating + Array(out.dropFirst(2))
        out += layouts + other
        if model.backup.isOn {
            out.append(command("backup", String(localized: "Back Up Now"), "externaldrive.badge.icloud") { Task { await model.backUpNow() } })
        }
        return out
    }

    private func list(_ selection: ListSelection, _ id: String, _ title: String, _ symbol: String, detail: String = "", shortcut: String = "") -> PaletteEntry {
        let shell = shell
        return PaletteEntry(id: "list:" + id, section: .lists, title: title, detail: detail, symbol: symbol, keywords: detail + " go open", shortcut: shortcut) {
            shell.show(selection)
        }
    }

    private var lists: [PaletteEntry] {
        var out = SmartList.allCases.enumerated().map { i, l in list(.smart(l), l.rawValue, l.titleText, l.systemImage, shortcut: "⌘\(i + 1)") }
        out += [
            list(.allNotes, "notes", String(localized: "All Notes"), "note.text", shortcut: "⌘0"),
            list(.templates, "templates", String(localized: "Templates"), "doc.on.doc"),
            list(.archive, "archive", String(localized: "Archive"), "archivebox"),
            list(.trash, "trash", String(localized: "Recently Deleted"), "trash"),
        ]
        let context = model.store.context
        let areas = (try? context.fetch(FetchDescriptor<AreaItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        let areaNames = Dictionary(areas.map { ($0.recordID, $0.name) }, uniquingKeysWith: { a, _ in a })
        let projects = (try? context.fetch(FetchDescriptor<ProjectItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        out += projects.offered().map { p in
            let area = p.areaID.flatMap { areaNames[$0] }
            return list(.project(p.recordID), "project-" + p.recordID, p.title.orUntitled(String(localized: "Untitled Project")), "circle.dashed",
                        detail: area ?? String(localized: "Project"))
        }
        out += areas.sortedByOrder().map {
            list(.area($0.recordID), "area-" + $0.recordID, $0.name.orUntitled(String(localized: "Untitled Area")), "square.grid.2x2", detail: String(localized: "Area"))
        }
        let filters = (try? context.fetch(FetchDescriptor<FilterItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        out += filters.sortedByOrder().map {
            list(.filter($0.recordID), "filter-" + $0.recordID, $0.name.orUntitled(String(localized: "Untitled Filter")), "line.3.horizontal.decrease.circle",
                 detail: String(localized: "Filter"))
        }
        let folders = (try? context.fetch(FetchDescriptor<FolderItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        out += folders.sortedByOrder().map {
            list(.folder($0.recordID), "folder-" + $0.recordID, $0.name.orUntitled(String(localized: "Untitled Folder")), "folder", detail: String(localized: "Folder"))
        }
        out += model.stats.tags.map { list(.tag($0.name), "tag-" + $0.name, "#" + $0.name, "tag", detail: String(localized: "Tag")) }
        return out
    }

    private func entry(note n: TitleEntry) -> PaletteEntry {
        let shell = shell
        return PaletteEntry(id: "note:" + n.id, section: .notes, title: n.title.orUntitled(),
                            detail: n.isArchived ? String(localized: "Archived") : n.isTemplate ? String(localized: "Template") : "", symbol: n.isLocked ? "lock" : "note.text") {
            shell.open(.note(n.id))
        }
    }

    private func entry(todo t: TitleEntry) -> PaletteEntry {
        let shell = shell
        return PaletteEntry(id: "todo:" + t.id, section: .todos, title: t.title.orUntitled(), symbol: "circle") { shell.open(.todo(t.id)) }
    }

    /// Commands, lists and the latest notes at once; with thousands of notes the rest takes a moment longer.
    private func load() async {
        let container = model.store.container
        let fixed = commands + lists
        entries = fixed + ((try? TitleEntry.notes(from: container, limit: 6)) ?? []).map(entry(note:))
        search()
        let (notes, todos) = await Task.detached(priority: .userInitiated) {
            ((try? TitleEntry.notes(from: container)) ?? [], (try? TitleEntry.openTodos(from: container)) ?? [])
        }.value
        guard !Task.isCancelled else { return }
        entries = fixed + notes.map(entry(note:)) + todos.map(entry(todo:))
        if !text.isEmpty { search() }
    }
}
