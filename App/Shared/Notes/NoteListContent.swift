import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// Notes in a folder, or all notes. Pinned notes first, then the chosen sort.
struct NoteListContent: View {
    let selection: ListSelection

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && !$0.archived }) private var notes: [NoteItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]
    @AppStorage("noteSort") private var sort: NoteSort = .edited

    var body: some View {
        let shown = sorted(notes.filter(belongs))
        let pinned = shown.filter(\.pinned), rest = shown.filter { !$0.pinned }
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
                ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Create one with the New Note button."))
                    .allowsHitTesting(false)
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
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") {
                    if let id = model.createNote(in: selection) { shell.open(.note(id)) }
                }
            }
        }
    }

    private func belongs(_ note: NoteItem) -> Bool {
        if case .folder(let id) = selection { return note.folderID == id }
        return true
    }

    private func sorted(_ notes: [NoteItem]) -> [NoteItem] {
        switch sort {
        case .edited: notes.sorted { $0.updated > $1.updated }
        case .created: notes.sorted { $0.created > $1.created }
        case .title: notes.sorted { $0.title.orUntitled().localizedStandardCompare($1.title.orUntitled()) == .orderedAscending }
        }
    }

    private var title: String {
        if case .folder(let id) = selection {
            return folders.first { $0.recordID == id }?.name.orUntitled(String(localized: "Untitled Folder")) ?? ""
        }
        return String(localized: "All Notes")
    }
}

/// A note row that opens the note, with pin/move/duplicate/delete actions and drag to folders.
struct NoteLinkRow: View {
    let note: NoteItem
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        ItemLink(item: .note(note.recordID)) {
            NoteRow(note: note)
        }
        .draggable(DragPayload.note(note.recordID))
        .swipeActions(edge: .leading) {
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
                .tint(.orange)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
        .contextMenu {
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin") { togglePin() }
            MoveToFolderMenu(noteID: note.recordID, current: note.folderID)
            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate() }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if note.pinned {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                }
                Text(note.title.orUntitled()).font(.headline).lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(note.updated, format: .relative(presentation: .named))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                Text(note.preview.isEmpty ? String(localized: "No additional text") : note.preview)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.subheadline)
            if !note.tags.isEmpty {
                Text(note.tags.map { "#\($0)" }.joined(separator: " "))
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
