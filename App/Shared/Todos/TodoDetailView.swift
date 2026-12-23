import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// "From “Meeting notes”": opens the note a todo was made from. Nothing if the note is gone.
private struct SourceNoteButton: View {
    let open: () -> Void
    @Query private var notes: [NoteItem]

    init(noteID: String, open: @escaping () -> Void) {
        self.open = open
        _notes = Query(filter: #Predicate { $0.recordID == noteID && $0.deletedAt == nil })
    }

    var body: some View {
        if let note = notes.first {
            Button(action: open) {
                Label {
                    Text("From “\(note.title.orUntitled())”")
                } icon: {
                    Image(systemName: "note.text")
                }
            }
            .help("Open the note this todo was made from. Completing or renaming the todo updates its line there.")
        }
    }
}

/// Every field of one todo. Each change is saved to the index as you make it.
///
/// On the Mac dates, status and the like are a row of chips: in a dialog in the main window, beside the list in the
/// menu bar popup. On iPhone it is a sheet with a row for each.
struct TodoDetailView: View {
    let todoID: String
    /// The menu bar popup has the actions in a bar on top; the dialog and the sheet have their own.
    let showsActionBar: Bool
    /// Set where the details lie over the board: the bar then has a ✕.
    let close: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @Query private var items: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @FocusState private var titleFocused: Bool
    @FocusState private var notesFocused: Bool
    @State private var ownHistory = false
    /// The dialog's bar opens it too.
    private let history: Binding<Bool>?
    private var showingHistory: Bool {
        get { history?.wrappedValue ?? ownHistory }
        nonmutating set { if let history { history.wrappedValue = newValue } else { ownHistory = newValue } }
    }
    /// Bumped after a restore so the text fields reload from the store (see NoteEditorView).
    @State private var generation = 0

    #if os(macOS)
    private let isCompact = true
    #else
    private let isCompact = false
    #endif

    init(todoID: String, showsActionBar: Bool = false, history: Binding<Bool>? = nil, close: (() -> Void)? = nil) {
        self.todoID = todoID
        self.showsActionBar = showsActionBar
        self.close = close
        self.history = history
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        Group {
            if let todo = items.first, todo.deletedAt == nil {
                form(todo)
                    .id(generation)
                    .sheet(isPresented: history ?? $ownHistory) {
                        VersionHistoryView(path: RecordPath(.todo, todoID)) { generation += 1 }
                    }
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
        .navigationBarTitleDisplayModeInline()
    }

    private func form(_ todo: TodoItem) -> some View {
        VStack(spacing: 0) {
            #if os(macOS)
            if showsActionBar { actionBar(todo) }
            #endif
            ScrollViewReader { scroll in
                fields(todo) { id in withAnimation { scroll.scrollTo(id, anchor: .bottom) } }
            }
        }
    }

    #if os(macOS)
    private func actionBar(_ todo: TodoItem) -> some View {
        DetailActionBar {
            RelativeDateText(date: todo.updated) { String(localized: "Edited \($0)") }
                .help("Created \(todo.created.formatted(date: .abbreviated, time: .shortened))")
        } actions: {
            Menu("More", systemImage: "ellipsis") {
                CopyLinkButton(item: .todo(todoID))
                Button("Version History…", systemImage: "clock.arrow.circlepath") { showingHistory = true }
            }
            Button("Delete Todo", systemImage: "trash") { delete() }
                .help("Delete this todo")
            if let close {
                Button("Close", systemImage: "xmark", action: close)
                    .help("Close (Esc)")
            }
        }
    }
    #endif

    private func fields(_ todo: TodoItem, reveal: @escaping (CommentField) -> Void) -> some View {
        CardForm {
            if model.hasUnseenConflict(RecordPath(.todo, todoID)) {
                Section {
                    ConflictBanner(path: RecordPath(.todo, todoID)) { showingHistory = true }
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    TodoCheckbox(todo: todo, font: .title2)
                    DraftText(value: todo.title, prompt: "Title", style: .title, focus: $titleFocused) { new in
                        model.update(Todo.self, id: todoID) { $0.title = new }
                    }
                    .font(Self.titleFont)
                }
                HStack(alignment: .firstTextBaseline) {
                    DraftText(value: todo.notes, prompt: "Notes", style: .multiline, focus: $notesFocused) { new in
                        model.update(Todo.self, id: todoID) { $0.notes.text = new }
                    }
                    .lineLimit((isCompact ? 1 : 3)...)
                    AddPictureButton { model.addPictures($0, toNotesOf: todoID) }
                }
                .takesPictures(isWriting: notesFocused) { model.addPictures($0, toNotesOf: todoID) }
                PictureThumbnails(sources: todo.pictureSources) { model.removePicture($0, fromNotesOf: todoID) }
                LinksInText(text: todo.notes)
                if let noteID = todo.sourceNoteID {
                    SourceNoteButton(noteID: noteID) { openSourceNote(noteID) }
                }
                #if os(macOS)
                TodoChips(todo: todo, projects: projects.offered(with: todo.projectID))
                #endif
            }

            if todo.parentID == nil {
                SubtasksSection(parentID: todoID)
            }

            if !isCompact { properties(todo) }

            CommentsSection(todoID: todoID, reveal: reveal)

            if !isCompact {
                Section {
                    Button("Version History…", systemImage: "clock.arrow.circlepath") { showingHistory = true }
                    Button("Delete Todo", systemImage: "trash", role: .destructive, action: delete)
                        .tint(.red)
                        .listItemTint(.fixed(.red))
                } footer: {
                    Text("Created \(todo.created.formatted(date: .abbreviated, time: .shortened)) · Edited \(todo.updated.formatted(.relative(presentation: .named)))")
                }
            }
        }
        .formStyle(.grouped)
        // A Mac form would show every placeholder as a label beside its field.
        .labelsVisibility(isCompact ? .hidden : .automatic)
        .onAppear { if todo.title.isEmpty { titleFocused = true } }
    }

    /// Dates, repeating, reminders, status, priority, project and tags, each on a row of its own.
    @ViewBuilder private func properties(_ todo: TodoItem) -> some View {
        Section {
            PlanDateField(label: "When", systemImage: "calendar", value: todo.startDate, allowsTime: true) { new in
                model.update(Todo.self, id: todoID) { $0.start = new; if new != nil { $0.someday = false } }
            }
            PlanDateField(label: "Deadline", systemImage: "flag", value: todo.deadlineDate, allowsTime: true) { new in
                model.update(Todo.self, id: todoID) { $0.deadline = new }
            }
            Toggle(isOn: Binding(get: { todo.someday }, set: { v in model.update(Todo.self, id: todoID) { $0.someday = v; if v { $0.start = nil } } })) {
                Label("Someday", systemImage: SmartList.someday.systemImage)
            }
        }

        if todo.parentID == nil {
            RepeatSection(todoID: todoID)
        }

        RemindersSection(todoID: todoID)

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
            Picker(selection: Binding(get: { todo.projectID }, set: { p in model.update(Todo.self, id: todoID) { $0.project = p } })) {
                Text("None").tag(String?.none)
                ForEach(projects.offered(with: todo.projectID)) { Text($0.displayTitle).tag(Optional($0.recordID)) }
            } label: {
                Label("Project", systemImage: "folder")
            }
        }

        Section("Tags") {
            TagsField(tags: todo.tagNames, suggestions: model.stats.tags.map(\.name)) { new in
                model.update(Todo.self, id: todoID) { $0.tags = new }
            }
        }
    }

    /// On the Mac not `.title3`, as large as it is: two of its lines take 41.67 points, the field gets 41.5, and AppKit
    /// then leaves out the second line.
    private static var titleFont: Font {
        #if os(macOS)
        .system(size: 15, weight: .semibold)
        #else
        .title3.weight(.semibold)
        #endif
    }

    private func delete() {
        model.trashTodo(todoID, undoManager: undoManager)
        shell.close([.todo(todoID)])
        #if os(iOS)
        dismiss()
        #endif
    }

    private func openSourceNote(_ noteID: String) {
        // Close the sheet or dialog so the note shows.
        shell.todoSheet = nil
        shell.open(.note(noteID))
    }
}

/// The iPhone todo sheet: the detail form with a Done button.
struct TodoSheet: View {
    let todoID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TodoDetailView(todoID: todoID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
        }
        // The screen's own message is behind this sheet.
        .overlay(alignment: .bottom) { ToastView() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Subtasks

/// A simple checklist inside a todo. Subtasks are todos with `parent` set; they don't appear in lists.
struct SubtasksSection: View {
    let parentID: String
    @Environment(AppModel.self) private var model
    @Query private var subtasks: [TodoItem]
    @State private var newTitle = ""
    @FocusState private var adding: Bool
    @Environment(\.labelsVisibility) private var labels
    @Environment(\.undoManager) private var undoManager

    init(parentID: String) {
        self.parentID = parentID
        _subtasks = Query(filter: #Predicate<TodoItem> { $0.parentID == parentID && $0.deletedAt == nil })
    }

    var body: some View {
        Section {
            ForEach(subtasks.sortedByOrder()) { sub in
                HStack {
                    Button {
                        model.setTodoDone(sub.recordID, sub.isOpen)
                    } label: {
                        Image(systemName: sub.isOpen ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(sub.isOpen ? Color.secondary : model.appearance.accentColor)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(sub.isOpen ? Text("Mark as done") : Text("Mark as not done"))
                    DraftText(value: sub.title, prompt: "Subtask") { new in
                        model.update(Todo.self, id: sub.recordID) { $0.title = new }
                    }
                    .strikethrough(!sub.isOpen)
                    .foregroundStyle(sub.isOpen ? .primary : .secondary)
                    #if os(macOS)
                    Button {
                        model.trashTodo(sub.recordID, undoManager: undoManager)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Delete subtask"))
                    #endif
                }
                .swipeActions(allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) { model.trashTodo(sub.recordID, undoManager: undoManager) }
                        .tint(.red)
                }
            }
            .onMove { offsets, destination in
                model.perform { try model.store.moveTodos(subtasks.sortedByOrder().map(\.recordID), fromOffsets: offsets, toOffset: destination) }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(.tint).accessibilityHidden(true)
                TextField("Add subtask", text: $newTitle, prompt: labels == .hidden ? Text("Add subtask") : nil)
                    .focused($adding)
                    .submitLabel(.next)
                    .onSubmit {
                        model.perform { try model.store.addSubtask(to: parentID, title: newTitle) }
                        if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                            newTitle = ""
                            adding = true
                            // The first subtask makes the list build this field anew, without the cursor. Put it back once that is done.
                            Task {
                                try? await Task.sleep(for: .milliseconds(50))
                                adding = true
                            }
                        }
                    }
            }
        } header: {
            let done = subtasks.filter { !$0.isOpen }.count
            if subtasks.isEmpty { Text("Subtasks") } else { Text("Subtasks \(done)/\(subtasks.count)") }
        }
    }
}

// MARK: - Reminders

/// The todo's reminders, each with the moment it fires, and an Add menu.
struct RemindersSection: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [TodoItem]
    @State private var custom: Date?

    init(todoID: String) {
        self.todoID = todoID
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        // Reminder rules are not in the query projection; read the record (it changes with the item).
        let todo = items.first.flatMap { _ in try? model.store.record(Todo.self, id: todoID) }
        Section {
            if let todo {
                ForEach(Array(todo.reminders.enumerated()), id: \.offset) { i, rule in
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.label)
                                if let note = firesText(rule, todo) {
                                    Text(note).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: "bell")
                        }
                        Spacer()
                        Button {
                            remove(i)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Remove reminder"))
                    }
                }
                if let custom {
                    HStack {
                        DatePicker("Remind me", selection: Binding(get: { custom }, set: { self.custom = $0 }), in: Date.now...)
                        Button("Add") { add(.at(PlanDate(instant: custom))); self.custom = nil }
                            .buttonStyle(.borderless)
                            .fontWeight(.semibold)
                    }
                }
                Menu {
                    addOptions(todo)
                } label: {
                    Label("Add Reminder", systemImage: "plus")
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            if model.notificationsDenied, !(todo?.reminders.isEmpty ?? true) {
                Text("Notifications are turned off for this app in System Settings, so reminders won’t alert.")
            }
        }
    }

    @ViewBuilder
    private func addOptions(_ todo: Todo) -> some View {
        if let start = todo.start {
            Button(start.time == nil ? "On the Start Day (\(defaultTimeText))" : "At Start Time") { add(.beforeStart(.zero)) }
        }
        if let deadline = todo.deadline {
            Button(deadline.time == nil ? "On the Deadline (\(defaultTimeText))" : "At Deadline") { add(.beforeDeadline(.zero)) }
            if deadline.time != nil {
                Button("1 Hour Before Deadline") { add(.beforeDeadline(ReminderOffset(hours: 1))) }
            }
            Button("1 Day Before Deadline") { add(.beforeDeadline(ReminderOffset(days: 1))) }
            Button("1 Week Before Deadline") { add(.beforeDeadline(ReminderOffset(days: 7))) }
        }
        Divider()
        Button("In 1 Hour") { add(.at(PlanDate(instant: .now.addingTimeInterval(3600)))) }
        Button("Tomorrow at \(defaultTimeText)") {
            add(.at(PlanDate(LocalDate.today().adding(days: 1), time: AppConfig.defaultReminderTime)))
        }
        Button("Custom…") {
            custom = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
        }
    }

    private var defaultTimeText: String {
        PlanDate(.today(), time: AppConfig.defaultReminderTime).instant().formatted(date: .omitted, time: .shortened)
    }

    private func firesText(_ rule: ReminderRule, _ todo: Todo) -> String? {
        guard let date = rule.fireDate(start: todo.start, deadline: todo.deadline, defaultTime: AppConfig.defaultReminderTime) else {
            return switch rule {
            case .beforeStart: String(localized: "Needs a “When” date")
            case .beforeDeadline: String(localized: "Needs a deadline")
            case .at: nil
            }
        }
        if date <= .now { return String(localized: "Passed") }
        if case .at = rule { return nil }
        return PlanDate(instant: date).displayText
    }

    private func add(_ rule: ReminderRule) {
        model.update(Todo.self, id: todoID) { if !$0.reminders.contains(rule) { $0.reminders.append(rule) } }
        model.allowReminders()
    }

    private func remove(_ index: Int) {
        model.update(Todo.self, id: todoID) { if $0.reminders.indices.contains(index) { $0.reminders.remove(at: index) } }
    }
}

extension ReminderRule {
    var label: String {
        switch self {
        case .at(let d):
            let withTime = d.time == nil ? PlanDate(d.day, time: AppConfig.defaultReminderTime) : d
            return withTime.displayText
        case .beforeStart(let text):
            guard let o = ReminderOffset(iso: text) else { return text }
            return o == .zero ? String(localized: "At start time") : String(localized: "\(o.displayText) before start")
        case .beforeDeadline(let text):
            guard let o = ReminderOffset(iso: text) else { return text }
            return o == .zero ? String(localized: "At deadline") : String(localized: "\(o.displayText) before deadline")
        }
    }
}

extension ReminderOffset {
    /// "1 day", "2 hours, 30 minutes".
    var displayText: String {
        Duration.seconds((days * 1440 + minutes) * 60)
            .formatted(.units(allowed: [.weeks, .days, .hours, .minutes], width: .wide, maximumUnitCount: 2))
    }
}

extension PlanDate {
    /// The local wall-clock day and minute of an instant.
    init(instant: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.hour, .minute], from: instant)
        self.init(LocalDate(instant, calendar: calendar), time: LocalTime(hour: c.hour!, minute: c.minute!))
    }
}

// MARK: - Links in the notes

/// The web addresses in a todo's notes, to open them: in the text field itself they can only be edited.
struct LinksInText: View {
    let text: String

    var body: some View {
        let links = WebLinks.find(in: text)
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(links.prefix(8).enumerated()), id: \.offset) { _, link in
                    Link(destination: link.url) {
                        Label {
                            Text(link.url.shortText).lineLimit(1).truncationMode(.middle)
                        } icon: {
                            Image(systemName: link.url.scheme == "mailto" ? "envelope" : "link")
                        }
                        .labelStyle(CompactLabelStyle())
                    }
                    .help(link.url.absoluteString)
                }
            }
            .font(.callout)
            .buttonStyle(.borderless)
        }
    }
}
