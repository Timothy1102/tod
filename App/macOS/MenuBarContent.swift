import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The menu bar popover: a quick-add field, today's todos (checkable), pinned and recent notes,
/// and a way into the main window.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil })
    private var todos: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(Self.recentNotes) private var recent: [NoteItem]
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && $0.pinned && !$0.archived }, sort: \NoteItem.updated, order: .reverse)
    private var pinned: [NoteItem]

    private static var recentNotes: FetchDescriptor<NoteItem> {
        var d = FetchDescriptor<NoteItem>(
            predicate: #Predicate { $0.deletedAt == nil && !$0.archived && $0.templateRaw == nil },
            sortBy: [SortDescriptor(\.updated, order: .reverse)]
        )
        d.fetchLimit = 8
        return d
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.hasFolder {
                MenuBarQuickAdd()
                    .padding(12)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        todaySection
                        notesSection
                    }
                    .padding(12)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ContentUnavailableView {
                    Label("No folder yet", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Open Notebook and choose your sync folder to start.")
                }
                .padding(.vertical, 12)
            }
            Divider()
            footer
        }
        .frame(width: 360)
        .modifier(CapturesOpenWindow())
    }

    // MARK: Sections

    @ViewBuilder private var todaySection: some View {
        let today = LocalDate.today()
        let shown = SmartList.today.filter(todos, today: today, lingering: model.lingering)
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Today", count: shown.filter(\.isOpen).count)
            if shown.isEmpty {
                Text("Nothing for today.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(shown) { todo in
                    MenuBarRow {
                        MacIntegration.shared.showMainWindow(opening: .todo(todo.recordID))
                    } content: {
                        TodoRow(todo: todo, projectTitle: projectTitle(todo), today: today)
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: shown.map(\.recordID))
    }

    @ViewBuilder private var notesSection: some View {
        let pinnedIDs = Set(pinned.map(\.recordID))
        let notes = Array((pinned + recent.filter { !pinnedIDs.contains($0.recordID) }).prefix(6))
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader(pinned.isEmpty ? "Recent Notes" : "Notes", count: nil)
                ForEach(notes) { note in
                    MenuBarRow {
                        MacIntegration.shared.showMainWindow(opening: .note(note.recordID))
                    } content: {
                        HStack(spacing: 8) {
                            Image(systemName: note.pinned ? "pin.fill" : "note.text")
                                .foregroundStyle(note.pinned ? Color.orange : Color.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(note.title.orUntitled()).lineLimit(1)
                                Text(note.updated, format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            SyncStatusView()
            Spacer()
            Button("Open Notebook") { MacIntegration.shared.showMainWindow() }
                .keyboardShortcut("o")
            Menu {
                SettingsLink { Text("Settings…") }
                    .keyboardShortcut(",")
                Divider()
                Button("Quit Notebook") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(Text("More"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func sectionHeader(_ title: LocalizedStringKey, count: Int?) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            if let count, count > 0 {
                Text(count, format: .number).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    private func projectTitle(_ todo: TodoItem) -> String? {
        guard let id = todo.projectID else { return nil }
        return projects.first { $0.recordID == id }?.title
    }
}

/// A clickable row with a hover highlight. Buttons inside it (a todo's checkbox) keep working.
private struct MenuBarRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        content()
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(hovering ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityAction(named: Text("Open in Notebook"), action)
    }
}

/// "New todo" for the popover: quick-add text with chips; Return adds to the Inbox (or wherever the
/// text says) and keeps the field ready for the next one.
private struct MenuBarQuickAdd: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var ignoring: Set<String> = []
    @State private var added: String?
    @FocusState private var focused: Bool

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(text)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "plus.circle.fill").foregroundStyle(.tint).imageScale(.large)
                TextField("New todo", text: $text)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { add(parse) }
            }
            if !parse.tokens.isEmpty {
                QuickAddChips(result: parse) { ignoring.formUnion($0.map { $0.lowercased() }) }
                    .padding(.leading, 28)
            } else if let added {
                Label("Added to \(added)", systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.15), value: parse.tokens.isEmpty)
        .animation(.snappy(duration: 0.15), value: added)
        .onChange(of: text) { if text.isEmpty { ignoring = [] } else { added = nil } }
        .onAppear { focused = true }
    }

    private func add(_ parse: QuickAddResult) {
        guard let id = model.createTodo(title: text, in: nil, parse: parse) else { return }
        text = ""
        ignoring = []
        added = model.destinationName(ofTodo: id)
        Task { await model.syncNow() }
    }
}

extension AppModel {
    /// Where a new todo shows up, for "Added to …" confirmations.
    func destinationName(ofTodo id: String) -> String {
        guard let todo = try? store.record(Todo.self, id: id) else { return SmartList.inbox.titleText }
        if let p = todo.project, let project = try? store.record(Project.self, id: p) {
            return project.title.orUntitled(String(localized: "Untitled Project"))
        }
        if let first = [todo.start?.day, todo.deadline?.day].compactMap({ $0 }).min() {
            return first <= LocalDate.today() ? SmartList.today.titleText : SmartList.upcoming.titleText
        }
        if todo.someday { return SmartList.someday.titleText }
        return SmartList.inbox.titleText
    }
}
