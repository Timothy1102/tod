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
        ItemList {
            if !pinned.isEmpty {
                Section("Pinned") {
                    ForEach(pinned) { NoteLinkRow(note: $0) }
                }
            }
            Section(pinned.isEmpty ? "" : String(localized: "Notes")) {
                ForEach(rest) { NoteLinkRow(note: $0) }
            }
        }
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

/// A note row that opens the note, with pin/archive/move/duplicate/delete actions and drag to folders.
struct NoteLinkRow: View {
    let note: NoteItem
    /// Search words to highlight; the snippet then shows where they matched.
    var highlight: SearchQuery?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        ItemLink(item: .note(note.recordID)) {
            NoteRow(note: note, highlight: highlight)
        }
        .draggable(DragPayload.note(note.recordID))
        .swipeActions(edge: .leading) {
            if !note.archived {
                Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
                    .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") { toggleArchive() }
                .tint(.indigo)
        }
        .contextMenu {
            if !note.archived {
                Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
            }
            MoveToFolderMenu(noteID: note.recordID, current: note.folderID)
            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate() }
            Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") { toggleArchive() }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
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
        if shell.detail == .note(note.recordID) { shell.detail = nil }
        model.perform { try model.store.trash(Note.self, id: note.recordID) }
    }
}

/// Title, snippet and date of one note.
struct NoteRow: View {
    let note: NoteItem
    var highlight: SearchQuery?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if note.pinned && !note.archived {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                }
                HighlightedText(note.title.orUntitled(), query: highlight).font(.headline).lineLimit(1)
                if model.hasUnseenConflict(RecordPath(.note, note.recordID)) {
                    ConflictBadge()
                }
                if note.archived && highlight != nil {
                    Text("Archived")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(note.updated, format: .relative(presentation: .named))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                if let snippet = highlight?.snippet(in: note.plainText) {
                    HighlightedText(segments: snippet)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(note.preview.isEmpty ? String(localized: "No additional text") : note.preview)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .font(.subheadline)
            if !note.tagNames.isEmpty {
                Text(note.tagNames.map { "#\($0)" }.joined(separator: " "))
                    .font(.caption)
                    .foregroundStyle(.tint)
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
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }, sort: \FolderItem.order) private var folders: [FolderItem]

    var body: some View {
        Menu("Move to Folder", systemImage: "folder") {
            Button("No Folder") { move(nil) }
                .disabled(current == nil)
            ForEach(flattened(parent: nil, depth: 0), id: \.0.recordID) { folder, depth in
                Button(String(repeating: "    ", count: depth) + folder.name.orUntitled(String(localized: "Untitled Folder"))) {
                    move(folder.recordID)
                }
                .disabled(folder.recordID == current)
            }
        }
    }

    private func move(_ folder: String?) {
        model.update(Note.self, id: noteID) { $0.folder = folder }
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
