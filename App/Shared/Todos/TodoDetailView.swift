import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// Every field of one todo. Each change is saved to the index as you make it.
struct TodoDetailView: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Query private var items: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }, sort: \ProjectItem.order) private var projects: [ProjectItem]
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil }) private var notes: [NoteItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil }) private var allTodos: [TodoItem]
    @FocusState private var titleFocused: Bool

    init(todoID: String) {
        self.todoID = todoID
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        Group {
            if let todo = items.first, todo.deletedAt == nil {
                form(todo)
            } else if items.first?.deletedAt != nil {
                ContentUnavailableView {
                    Label("In Recently Deleted", systemImage: "trash")
                } actions: {
                    Button("Restore") { model.perform { try model.store.restoreTodo(id: todoID) } }
                }
            } else {
                ContentUnavailableView("Todo not found", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(String(localized: "Todo"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func form(_ todo: TodoItem) -> some View {
        Form {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        model.setTodoDone(todoID, todo.isOpen)
                    } label: {
                        Image(systemName: todo.isOpen ? "circle" : "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(todo.isOpen ? Color.secondary : Color.accentColor)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(todo.isOpen ? Text("Mark as done") : Text("Mark as not done"))
                    DraftText(value: todo.title, prompt: "Title", focus: $titleFocused) { new in
                        model.update(Todo.self, id: todoID) { $0.title = new }
                    }
                    .font(.title3.weight(.semibold))
                }
                DraftText(value: todo.notes, prompt: "Notes", style: .multiline) { new in
                    model.update(Todo.self, id: todoID) { $0.body = new }
                }
                .lineLimit(3...)
            }

            Section {
                Picker(selection: Binding(get: { todo.status }, set: { s in model.update(Todo.self, id: todoID) { $0.setStatus(s) } })) {
                    ForEach(TodoStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Label("Status", systemImage: "circle.dashed")
                }
                Picker(selection: Binding(get: { todo.priority }, set: { p in model.update(Todo.self, id: todoID) { $0.priority = p } })) {
                    ForEach(Priority.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Label("Priority", systemImage: "exclamationmark")
                }
            }

            Section {
                PlanDateField(label: "When", systemImage: "calendar", value: todo.startDate) { new in
                    model.update(Todo.self, id: todoID) { $0.start = new; if new != nil { $0.someday = false } }
                }
                PlanDateField(label: "Deadline", systemImage: "flag", value: todo.deadlineDate) { new in
                    model.update(Todo.self, id: todoID) { $0.deadline = new }
                }
                Toggle(isOn: Binding(get: { todo.someday }, set: { v in model.update(Todo.self, id: todoID) { $0.someday = v; if v { $0.start = nil } } })) {
                    Label("Someday", systemImage: "archivebox")
                }
            }

            Section {
                Picker(selection: Binding(get: { todo.projectID }, set: { p in model.update(Todo.self, id: todoID) { $0.project = p } })) {
                    Text("None").tag(String?.none)
                    ForEach(projects) { Text($0.title.orUntitled(String(localized: "Untitled Project"))).tag(Optional($0.recordID)) }
                } label: {
                    Label("Project", systemImage: "folder")
                }
            }

            Section("Tags") {
                TagsField(tags: todo.tags, suggestions: TagUsage.from(notes: notes, todos: allTodos).map(\.name)) { new in
                    model.update(Todo.self, id: todoID) { $0.tags = new }
                }
            }

            Section {
                Button("Delete Todo", systemImage: "trash", role: .destructive) {
                    model.perform { try model.store.trash(Todo.self, id: todoID) }
                    #if os(macOS)
                    shell.detail = nil
                    #else
                    dismiss()
                    #endif
                }
            } footer: {
                Text("Created \(todo.created.formatted(date: .abbreviated, time: .shortened)) · Edited \(todo.updated.formatted(.relative(presentation: .named)))")
            }
        }
        .formStyle(.grouped)
        .onAppear { if todo.title.isEmpty { titleFocused = true } }
    }
}
