import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// Notes in a folder, all notes, or the archive. Pinned notes first, then the chosen sort.
struct NoteListContent: View {
    let selection: ListSelection

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query private var notes: [NoteItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]
    @AppStorage("noteSort") private var sort: NoteSort = .edited

    init(selection: ListSelection) {
        self.selection = selection
        // Reads no more notes than the list needs; `belongs` makes the exact choice.
        _notes = switch selection {
        case .folder(let id): Query(filter: #Predicate { $0.deletedAt == nil && $0.folderID == id })
        case .archive: Query(filter: #Predicate { $0.deletedAt == nil && $0.archived })
        case .templates: Query(filter: #Predicate { $0.deletedAt == nil && $0.templateRaw != nil })
        default: Query(filter: #Predicate { $0.deletedAt == nil })
        }
    }

    var body: some View {
        let shown = sorted(notes.filter(belongs))
        let isArchive = selection == .archive || selection == .templates
        let pinned = isArchive ? [] : shown.filter(\.pinned), rest = isArchive ? shown : shown.filter { !$0.pinned }
        let order = (pinned + rest).map { DetailItem.note($0.recordID) }
        ItemList(order: order) {
            if pinned.isEmpty {
                // Without a section: an empty header would leave a gap and a line.
                ForEach(rest) { NoteLinkRow(note: $0) }
            } else {
                Section("Pinned") {
                    ForEach(pinned) { NoteLinkRow(note: $0) }
                }
                Section("Notes") {
                    ForEach(rest) { NoteLinkRow(note: $0) }
                }
            }
        }
        #if os(macOS)
        .modifier(OpensANote(list: selection, order: order))
        #endif
        .overlay {
            if shown.isEmpty {
                emptyState.allowsHitTesting(selection == .templates)
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem {
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $sort) {
                        ForEach(NoteSort.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            }
            if selection == .templates {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Template", systemImage: "plus") {
                        if let id = model.createTemplate() { shell.open(.note(id)) }
                    }
                }
            } else if !isArchive {
                ToolbarItem(placement: .primaryAction) {
                    NewNoteButton(context: selection)
                }
            }
        }
    }

    private func belongs(_ note: NoteItem) -> Bool {
        if selection == .templates { return note.isTemplate }
        if note.isTemplate { return false }
        switch selection {
        case .archive: return note.archived
        case .folder(let id): return !note.archived && note.folderID == id
        default: return !note.archived
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch selection {
        case .archive:
            ContentUnavailableView("Archive is empty", systemImage: "archivebox",
                                   description: Text("Archived notes leave your lists but stay searchable. Archive a note from its menu."))
        case .folder:
            ContentUnavailableView("Empty folder", systemImage: "folder",
                                   description: Text("Create a note here with the New Note button, or drag notes onto the folder."))
        case .templates:
            ContentUnavailableView {
                Label("No Templates", systemImage: "doc.on.doc")
            } description: {
                Text("A template is a note you start other notes from: meeting notes, a weekly review, your daily note. Make any note a template from its More menu.")
            } actions: {
                Button("Add Starter Templates") { model.perform { try model.store.addStarterTemplates() } }
            }
        default:
            ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Create one with the New Note button."))
        }
    }

    private func sorted(_ notes: [NoteItem]) -> [NoteItem] {
        switch sort {
        case .edited: notes.sorted { $0.updated > $1.updated }
        case .created: notes.sorted { $0.created > $1.created }
        case .title: notes.sorted { $0.title.orUntitled().localizedStandardCompare($1.title.orUntitled()) == .orderedAscending }
        }
    }

    private var title: String {
        switch selection {
        case .folder(let id): return folders.first { $0.recordID == id }?.name.orUntitled(String(localized: "Untitled Folder")) ?? ""
        case .archive: return String(localized: "Archive")
        case .templates: return String(localized: "Templates")
        default: return String(localized: "All Notes")
        }
    }
}

#if os(macOS)
/// The main window's note column is never empty while the list has notes: it shows the one you last read there, or the first.
struct OpensANote: ViewModifier {
    let list: ListSelection
    let order: [DetailItem]
    @Environment(ShellState.self) private var shell

    func body(content: Content) -> some View {
        content
            .onChange(of: order, initial: true) { open() }
            .onChange(of: shell.detail) { _, detail in
                if let detail, order.contains(detail) { shell.lastNotes[list] = detail } else { open() }
            }
    }

    private func open() {
        guard shell.opensTodosInDialog, shell.selection == list, shell.detail == nil, shell.chosen.isEmpty else { return }
        if let last = shell.lastNotes[list], order.contains(last) { shell.detail = last } else { shell.detail = order.first }
    }
}
#endif

/// A note row that opens the note, with pin/archive/move/duplicate/delete actions and drag to folders.
struct NoteLinkRow: View {
    let note: NoteItem
    /// Search words to highlight; the snippet then shows where they matched.
    var highlight: SearchQuery?
    /// The tag whose list this is: not said again on every note.
    var hiddenTag: String?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ItemLink(item: .note(note.recordID)) {
            NoteRow(note: note, highlight: highlight, hiddenTag: hiddenTag)
        }
        .draggable(DragPayload.note(note.recordID))
        .swipeActions(edge: .leading) {
            if !note.archived {
                Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
                    .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                .tint(.red)
            Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") { toggleArchive() }
                .tint(model.appearance.accentColor)
        }
        .contextMenu {
            let ids = targets
            if ids.count == 1 {
                if !note.archived {
                    Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
                }
                MoveToFolderMenu(noteID: note.recordID, current: note.folderID)
                Button("Duplicate", systemImage: "plus.square.on.square") { duplicate() }
                CopyLinkButton(item: .note(note.recordID))
                if !note.isTemplate { LockMenuItems(noteIDs: ids, isLocked: note.isLocked) }
                Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") { toggleArchive() }
            } else {
                Menu("Move to Folder", systemImage: "folder") { FolderMenuItems(noteIDs: ids) }
                Button("Archive", systemImage: "archivebox") {
                    shell.close(ids.map(DetailItem.note))
                    for id in ids { model.setArchived(id, true) }
                }
                LockMenuItems(noteIDs: ids, isLocked: false)
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                .keyboardShortcut(.delete, modifiers: [])
        }
    }

    /// This note, or all that are chosen if it is one of them.
    private var targets: [String] {
        shell.targets(at: .note(note.recordID)).compactMap { if case .note(let id) = $0 { id } else { nil } }
    }

    private func toggleArchive() {
        let archiving = !note.archived
        // An archived note leaves the list it was in; close it if it was open there.
        if archiving, highlight == nil, shell.detail == .note(note.recordID) { shell.detail = nil }
        model.setArchived(note.recordID, archiving)
    }

    private func togglePin() {
        model.update(Note.self, id: note.recordID) { $0.pinned.toggle() }
    }

    private func duplicate() {
        model.perform {
            guard let original = try model.store.record(Note.self, id: note.recordID) else { return }
            let copy = Note(title: original.title.isEmpty ? "" : String(localized: "\(original.title) copy"),
                            body: original.body, folder: original.folder, tags: original.tags)
            try model.store.save(copy)
            shell.open(.note(copy.id))
        }
    }

    private func delete() {
        let items = shell.targets(at: .note(note.recordID))
        shell.close(items)
        model.trash(items, undoManager: undoManager)
    }
}

/// Title, snippet and date of one note.
struct NoteRow: View {
    let note: NoteItem
    var highlight: SearchQuery?
    var hiddenTag: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        let title = note.title.orUntitled(), tags = note.tagNames.filter { $0.lowercased() != hiddenTag?.lowercased() }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if note.pinned && !note.archived {
                    Image(systemName: "pin.fill").font(.caption2).modifier(ReadableOnSelection(style: .orange))
                }
                if note.isLocked {
                    Image(systemName: "lock.fill").font(.caption2).modifier(ReadableOnSelection(style: .secondary)).accessibilityHidden(true)
                }
                HighlightedText(note.isTemplate ? NoteTemplates.readable(title) : title, query: highlight).font(.headline).lineLimit(1)
                if model.hasUnseenConflict(RecordPath(.note, note.recordID)) {
                    ConflictBadge()
                }
                if note.archived && highlight != nil {
                    Text("Archived")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(model.appearance.surfaces.fill, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                NoteDateText(date: note.updated)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if let snippet = highlight?.snippet(in: note.plainText) {
                    HighlightedText(segments: snippet)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(note.isLocked ? String(localized: "Locked") : note.preview.isEmpty ? String(localized: "No additional text") : note.isTemplate ? NoteTemplates.readable(note.preview) : note.preview)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .font(.subheadline)
            if !tags.isEmpty {
                Text(tags.map { "#\($0)" }.joined(separator: " "))
                    .font(.caption)
                    .modifier(ReadableOnSelection(style: .tint))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

/// "Move to Folder" submenu listing every folder, indented by depth.
struct MoveToFolderMenu: View {
    let noteID: String
    let current: String?

    var body: some View {
        Menu("Move to Folder", systemImage: "folder") { FolderMenuItems(noteIDs: [noteID], current: .some(current)) }
    }
}

struct FolderMenuItems: View {
    let noteIDs: [String]
    /// The folder they are in, which gets the tick; nil when that is not one and the same.
    var current: String??
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }, sort: \FolderItem.order) private var folders: [FolderItem]

    var body: some View {
        item(nil, String(localized: "No Folder"))
        ForEach(flattened(parent: nil, depth: 0), id: \.0.recordID) { folder, depth in
            item(folder.recordID, String(repeating: "    ", count: depth) + folder.name.orUntitled(String(localized: "Untitled Folder")))
        }
    }

    private func item(_ id: String?, _ title: String) -> some View {
        Toggle(title, isOn: Binding(get: { current == .some(id) }, set: { _ in
            for note in noteIDs { model.update(Note.self, id: note) { $0.folder = id } }
        }))
    }

    private func flattened(parent: String?, depth: Int) -> [(FolderItem, Int)] {
        guard depth < 20 else { return [] }
        return folders.filter { $0.parentID == parent }.sortedByOrder().flatMap { [($0, depth)] + flattened(parent: $0.recordID, depth: depth + 1) }
    }
}

/// "New Note", with the templates in its menu (a click makes a blank note).
struct NewNoteButton: View {
    let context: ListSelection?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && $0.templateRaw != nil }) private var templates: [NoteItem]

    var body: some View {
        if templates.isEmpty {
            Button("New Note", systemImage: "square.and.pencil", action: blank)
        } else {
            Menu("New Note", systemImage: "square.and.pencil") {
                Button("Blank Note", systemImage: "doc", action: blank)
                Section("From Template") {
                    ForEach(templates.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { t in
                        Button(t.title.orUntitled()) {
                            if let id = model.createNote(fromTemplate: t.recordID, in: context) { shell.open(.note(id)) }
                        }
                    }
                }
            } primaryAction: {
                blank()
            }
            .help("New note (hold for templates)")
        }
    }

    private func blank() {
        if let id = model.createNote(in: context) { shell.open(.note(id)) }
    }
}
