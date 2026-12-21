import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The middle column (Mac) or a pushed list (iPhone) for whatever the sidebar selected.
struct ContentListView: View {
    let selection: ListSelection

    var body: some View {
        switch selection {
        case .smart, .project: TodoListContent(selection: selection)
        case .allNotes, .folder: NoteListContent(selection: selection)
        case .tag(let tag): TagContent(tag: tag)
        case .trash: TrashContent()
        }
    }
}

/// Everything with one tag: its todos, then its notes.
struct TagContent: View {
    let tag: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }, sort: \TodoItem.order) private var todos: [TodoItem]
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil }, sort: \NoteItem.updated, order: .reverse) private var notes: [NoteItem]

    var body: some View {
        let key = tag.lowercased()
        let taggedTodos = todos.filter { $0.isOpen && $0.tags.contains { $0.lowercased() == key } }
        let taggedNotes = notes.filter { $0.tags.contains { $0.lowercased() == key } }
        let today = LocalDate.today()
        ItemList {
            Section {
                NewTodoField(context: .tag(tag))
            }
            if !taggedTodos.isEmpty {
                Section("Todos") {
                    ForEach(taggedTodos) { TodoLinkRow(todo: $0, projectTitle: nil, today: today) }
                }
            }
            if !taggedNotes.isEmpty {
                Section("Notes") {
                    ForEach(taggedNotes) { NoteLinkRow(note: $0) }
                }
            }
        }
        .navigationTitle("#\(tag)")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") {
                    if let id = model.createNote(in: .tag(tag)) { shell.open(.note(id)) }
                }
            }
        }
    }
}

/// Deleted notes, todos, projects and folders, with Restore. Files are removed for good after 30 days.
struct TrashContent: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt != nil }, sort: \NoteItem.deletedAt, order: .reverse) private var notes: [NoteItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt != nil }, sort: \TodoItem.deletedAt, order: .reverse) private var todos: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt != nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt != nil }) private var folders: [FolderItem]

    var body: some View {
        List {
            if !folders.isEmpty {
                Section("Folders") {
                    ForEach(folders) { f in
                        row(Label(f.name.orUntitled(String(localized: "Untitled Folder")), systemImage: "folder"), deleted: f.deletedAt) {
                            model.perform { try model.store.restore(Folder.self, id: f.recordID) }
                        }
                    }
                }
            }
            if !projects.isEmpty {
                Section("Projects") {
                    ForEach(projects) { p in
                        row(Label(p.title.orUntitled(String(localized: "Untitled Project")), systemImage: "folder.badge.gearshape"), deleted: p.deletedAt) {
                            model.perform { try model.store.restore(Project.self, id: p.recordID) }
                        }
                    }
                }
            }
            if !notes.isEmpty {
                Section("Notes") {
                    ForEach(notes) { n in
                        row(Label(n.title.orUntitled(), systemImage: "note.text"), deleted: n.deletedAt) {
                            model.perform { try model.store.restoreNote(id: n.recordID) }
                        }
                    }
                }
            }
            if !todos.isEmpty {
                Section("Todos") {
                    ForEach(todos) { t in
                        row(Label(t.title.orUntitled(), systemImage: "circle"), deleted: t.deletedAt) {
                            model.perform { try model.store.restoreTodo(id: t.recordID) }
                        }
                    }
                }
            }
        }
        .overlay {
            if notes.isEmpty && todos.isEmpty && projects.isEmpty && folders.isEmpty {
                ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("Deleted items stay here for 30 days."))
            }
        }
        .navigationTitle("Recently Deleted")
    }

    private func row(_ label: some View, deleted: Date?, restore: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                label
                if let deleted {
                    let days = max(0, 30 - (Calendar.current.dateComponents([.day], from: deleted, to: .now).day ?? 0))
                    Text("Deleted \(deleted.formatted(.relative(presentation: .named))) · removed in \(days) day(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Restore", action: restore).buttonStyle(.borderless)
        }
        .swipeActions { Button("Restore", systemImage: "arrow.uturn.backward", action: restore).tint(.blue) }
        .contextMenu { Button("Restore", systemImage: "arrow.uturn.backward", action: restore) }
    }
}

/// Matching todos and notes for a search (titles, note text, todo notes).
struct SearchResults: View {
    let text: String
    @Query private var todos: [TodoItem]
    @Query private var notes: [NoteItem]

    init(text: String) {
        self.text = text
        _todos = Query(filter: #Predicate<TodoItem> {
            $0.deletedAt == nil && ($0.title.localizedStandardContains(text) || $0.notes.localizedStandardContains(text))
        }, sort: \TodoItem.updated, order: .reverse)
        _notes = Query(filter: #Predicate<NoteItem> {
            $0.deletedAt == nil && ($0.title.localizedStandardContains(text) || $0.plainText.localizedStandardContains(text))
        }, sort: \NoteItem.updated, order: .reverse)
    }

    var body: some View {
        let today = LocalDate.today()
        ItemList {
            if !todos.isEmpty {
                Section("Todos") {
                    ForEach(todos) { TodoLinkRow(todo: $0, projectTitle: nil, today: today) }
                }
            }
            if !notes.isEmpty {
                Section("Notes") {
                    ForEach(notes) { NoteLinkRow(note: $0) }
                }
            }
        }
        .overlay {
            if todos.isEmpty && notes.isEmpty {
                ContentUnavailableView.search(text: text)
            }
        }
    }
}
