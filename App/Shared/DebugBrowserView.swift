import NotebookCore
import NotebookData
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The Phase 1 debug UI: plain lists of notes and todos on top of the real index and sync
/// engine, enough to run the two-device sync checks. Phase 2 replaces it with the real shell.
struct DebugBrowserView: View {
    enum Section: String, CaseIterable, Identifiable {
        case notes = "Notes", todos = "Todos"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var section: Section = .todos
    @State private var selectedNote: String?
    @State private var changingFolder = false
    @State private var folderError: String?

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .notes: NoteListView(selection: $selectedNote)
                case .todos: TodoListView()
                }
            }
            .navigationTitle(model.folderName ?? "Notebook")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $section) {
                        ForEach(Section.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await model.syncNow() }
                        }
                        Button("Change Folder…", systemImage: "folder") { changingFolder = true }
                        if let r = model.lastReport {
                            Text("Last pass: \(r.written.count) written, \(r.applied.count) read, \(r.conflicts.count) conflicts")
                        }
                    } label: {
                        SyncStatusView()
                    }
                }
            }
            .navigationDestination(item: $selectedNote) { id in
                NoteEditorView(noteID: id)
            }
        }
        .fileImporter(isPresented: $changingFolder, allowedContentTypes: [.folder]) { result in
            do { try model.choose(folder: try result.get()) } catch { folderError = error.localizedDescription }
        }
        .alert("Folder not changed", isPresented: Binding(get: { folderError != nil }, set: { if !$0 { folderError = nil } })) {
            Button("OK") { folderError = nil }
        } message: {
            Text(folderError ?? "")
        }
    }
}

// MARK: - Notes

struct NoteListView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil }, sort: \NoteItem.updated, order: .reverse)
    private var notes: [NoteItem]
    @Binding var selection: String?

    var body: some View {
        List {
            ForEach(notes) { note in
                Button {
                    selection = note.recordID
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title.isEmpty ? String(localized: "Untitled") : note.title).font(.headline)
                        if !note.preview.isEmpty {
                            Text(note.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Text(note.updated, format: .relative(presentation: .named))
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.store.trash(Note.self, id: note.recordID)
                    }
                }
                .contextMenu {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.store.trash(Note.self, id: note.recordID)
                    }
                }
            }
        }
        .overlay {
            if notes.isEmpty {
                ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Create one with +."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") {
                    let note = Note(title: "")
                    try? model.store.save(note)
                    selection = note.id
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }
    }
}

/// Plain-text editing for now; the rich editor arrives in Phase 3.
struct NoteEditorView: View {
    @Environment(AppModel.self) private var model
    let noteID: String
    @State private var note: Note?
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let binding = Binding($note) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Title", text: binding.title)
                        .font(.title.bold())
                        .textFieldStyle(.plain)
                        .padding([.horizontal, .top])
                    TextEditor(text: binding.body)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 12)
                }
            } else {
                ContentUnavailableView("Note not found", systemImage: "questionmark.folder")
            }
        }
        .onAppear { note = try? model.store.record(Note.self, id: noteID) }
        .onChange(of: note) { old, new in
            guard old != nil, let new else { return }
            // Autosave: the index updates after a short pause in typing; files follow from sync.
            saveTask?.cancel()
            saveTask = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                try? model.store.save(new)
            }
        }
        .onDisappear {
            saveTask?.cancel()
            if let note, note != (try? model.store.record(Note.self, id: noteID)) {
                try? model.store.save(note)
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - Todos

struct TodoListView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }, sort: \TodoItem.order)
    private var allTodos: [TodoItem]
    /// Open first, then done; each in manual order.
    private var todos: [TodoItem] { allTodos.filter(\.isOpen) + allTodos.filter { !$0.isOpen } }
    @State private var newTitle = ""
    @FocusState private var addFocused: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                    TextField("New todo", text: $newTitle)
                        .focused($addFocused)
                        .onSubmit(add)
                        .submitLabel(.done)
                }
            }
            Section {
                ForEach(todos) { todo in
                    TodoRow(todo: todo)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                try? model.store.trash(Todo.self, id: todo.recordID)
                            }
                        }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                try? model.store.trash(Todo.self, id: todo.recordID)
                            }
                        }
                }
            }
        }
        .overlay {
            if todos.isEmpty {
                ContentUnavailableView("Nothing to do", systemImage: "checkmark.circle")
                    .allowsHitTesting(false)
            }
        }
    }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let last = todos.filter(\.isOpen).map(\.order).max()
        let todo = Todo(title: title, order: last.map(FractionalIndex.after) ?? FractionalIndex.first)
        try? model.store.save(todo)
        newTitle = ""
        addFocused = true
    }
}

struct TodoRow: View {
    @Environment(AppModel.self) private var model
    let todo: TodoItem

    var body: some View {
        HStack(spacing: 12) {
            Button {
                toggle()
            } label: {
                Image(systemName: todo.isOpen ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(todo.isOpen ? Color.secondary : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.isOpen ? Text("Mark as done") : Text("Mark as not done"))
            .sensoryFeedback(.success, trigger: todo.isOpen) { old, new in old && !new }

            VStack(alignment: .leading, spacing: 2) {
                Text(todo.title)
                    .strikethrough(!todo.isOpen)
                    .foregroundStyle(todo.isOpen ? .primary : .secondary)
                HStack(spacing: 8) {
                    if todo.priority != .none {
                        Text(todo.priority.rawValue.capitalized).foregroundStyle(.orange)
                    }
                    if let deadline = todo.deadline {
                        Label(deadline, systemImage: "flag").labelStyle(.titleAndIcon)
                    }
                    ForEach(todo.tags, id: \.self) { Text("#\($0)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .animation(.snappy(duration: 0.25), value: todo.isOpen)
    }

    private func toggle() {
        guard var t = try? model.store.record(Todo.self, id: todo.recordID) else { return }
        t.setStatus(todo.isOpen ? .done : .todo)
        try? model.store.save(t)
    }
}
