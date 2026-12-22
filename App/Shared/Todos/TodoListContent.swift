import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// A list of todos: a smart list, a project or a saved filter. Has a "New todo" field at the top.
struct TodoListContent: View {
    let selection: ListSelection
    /// The iPhone Today screen also shows pinned notes.
    var showsPinnedNotes = false

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil })
    private var todos: [TodoItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID != nil })
    private var subtasks: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && $0.pinned && !$0.archived }, sort: \NoteItem.updated, order: .reverse)
    private var pinnedNotes: [NoteItem]
    @Query private var filterItems: [FilterItem]
    @State private var showCompleted: Bool
    @Environment(PromptState.self) private var prompts

    init(selection: ListSelection, showsPinnedNotes: Bool = false) {
        self.selection = selection
        self.showsPinnedNotes = showsPinnedNotes
        let filterID = if case .filter(let id) = selection { id } else { "" }
        _filterItems = Query(filter: #Predicate<FilterItem> { $0.recordID == filterID && $0.deletedAt == nil })
        // A filter that includes completed todos shows them right away.
        _showCompleted = State(initialValue: !filterID.isEmpty)
    }

    var body: some View {
        let today = LocalDate.today()
        let (open, completed) = rows(today: today)
        let progress = SubtaskProgress(subtasks)
        ItemList {
            if case .project(let id) = selection {
                ProjectHeader(projectID: id)
            }
            if selection != .smart(.logbook) {
                Section {
                    NewTodoField(context: selection)
                }
            }
            if selection == .smart(.upcoming) {
                ForEach(upcomingGroups(open, today: today), id: \.day) { group in
                    Section(group.day.startOfDay().formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        ForEach(group.todos) { row($0, today: today, progress: progress) }
                    }
                }
            } else {
                Section {
                    ForEach(open) { row($0, today: today, progress: progress) }
                        .onMove(perform: isReorderable ? { move(open, $0, $1) } : nil)
                }
            }
            if !completed.isEmpty {
                Section {
                    if showCompleted {
                        ForEach(completed) { row($0, today: today, progress: progress, showsProject: !isProject) }
                    }
                } header: {
                    Button {
                        withAnimation { showCompleted.toggle() }
                    } label: {
                        Label(showCompleted ? "Hide Completed" : "Show \(completed.count) Completed",
                              systemImage: showCompleted ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                }
            }
            if showsPinnedNotes {
                Section(pinnedNotes.isEmpty ? LocalizedStringKey("Notes") : "Pinned Notes") {
                    Button {
                        model.openDailyNote(shell: shell)
                    } label: {
                        Label("Today’s Note", systemImage: "calendar.day.timeline.left")
                    }
                    ForEach(pinnedNotes) { note in
                        ItemLink(item: .note(note.recordID)) { NoteRow(note: note) }
                    }
                }
            }
        }
        #if os(macOS)
        // Return expands the selected todo for editing in place; Escape (in the editor) closes it.
        .onKeyPress(.return) {
            guard case .todo(let id) = shell.detail, shell.expandedTodo != id else { return .ignored }
            withAnimation(.snappy(duration: 0.2)) { shell.expandedTodo = id }
            return .handled
        }
        .onChange(of: shell.detail) { _, new in
            if let expanded = shell.expandedTodo, new != .todo(expanded) {
                withAnimation(.snappy(duration: 0.2)) { shell.expandedTodo = nil }
            }
        }
        #endif
        .overlay {
            if open.isEmpty && completed.isEmpty && !(showsPinnedNotes && !pinnedNotes.isEmpty) && !isProject {
                emptyState.allowsHitTesting(false)
            }
        }
        .navigationTitle(title)
        .toolbar {
            if let filter {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit Filter", systemImage: "slider.horizontal.3") { prompts.editFilter(filter) }
                        .help("Change what this filter shows")
                }
            }
        }
        #if os(iOS)
        // The project header already shows the name in large type.
        .navigationBarTitleDisplayMode(isProject ? .inline : .automatic)
        #endif
        .animation(.snappy(duration: 0.25), value: open.map(\.recordID))
    }

    @ViewBuilder
    private func row(_ todo: TodoItem, today: LocalDate, progress: SubtaskProgress, showsProject: Bool = true) -> some View {
        #if os(macOS)
        if shell.expandedTodo == todo.recordID {
            TodoInlineEditor(todoID: todo.recordID)
                .tag(DetailItem.todo(todo.recordID))
        } else {
            TodoLinkRow(todo: todo, projectTitle: showsProject ? projectTitle(todo) : nil, today: today, subtasks: progress[todo.recordID])
        }
        #else
        TodoLinkRow(todo: todo, projectTitle: showsProject ? projectTitle(todo) : nil, today: today, subtasks: progress[todo.recordID])
        #endif
    }

    /// Open todos in the list's order, and (for projects) the completed ones separately.
    private func rows(today: LocalDate) -> ([TodoItem], [TodoItem]) {
        let lingering = model.lingering
        switch selection {
        case .smart(let list):
            return (list.filter(todos, today: today, lingering: lingering), [])
        case .project(let id):
            let mine = todos.filter { $0.projectID == id }
            let open = mine.filter { $0.isOpen || lingering.contains($0.recordID) }.sortedByOrder()
            let done = mine.filter { !$0.isOpen && !lingering.contains($0.recordID) }
                .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            return (open, done)
        case .filter:
            guard let filter else { return ([], []) }
            let all = filter.apply(to: todos, projects: projects, today: today, lingering: lingering)
            let isOpen = { (t: TodoItem) in t.isOpen || lingering.contains(t.recordID) }
            return (all.filter(isOpen), all.filter { !isOpen($0) })
        default:
            return ([], [])
        }
    }

    private func upcomingGroups(_ todos: [TodoItem], today: LocalDate) -> [(day: LocalDate, todos: [TodoItem])] {
        var groups: [(day: LocalDate, todos: [TodoItem])] = []
        for t in todos {
            let day = t.nextDate(after: today).day
            if groups.last?.day == day { groups[groups.count - 1].todos.append(t) } else { groups.append((day, [t])) }
        }
        return groups
    }

    private var isReorderable: Bool {
        switch selection {
        case .smart(let list): list.isReorderable
        case .project: true
        case .filter: filter?.sort == .manual
        default: false
        }
    }

    private var filter: SavedFilter? { filterItems.first?.saved }

    private func move(_ shown: [TodoItem], _ offsets: IndexSet, _ destination: Int) {
        model.perform { try model.store.moveTodos(shown.map(\.recordID), fromOffsets: offsets, toOffset: destination) }
    }

    private var isProject: Bool {
        if case .project = selection { true } else { false }
    }

    private func projectTitle(_ todo: TodoItem) -> String? {
        if case .project = selection { return nil }
        guard let id = todo.projectID else { return nil }
        return projects.first { $0.recordID == id }?.title
    }

    private var title: String {
        switch selection {
        case .smart(let list): list.titleText
        case .project(let id): projects.first { $0.recordID == id }?.title.orUntitled(String(localized: "Untitled Project")) ?? ""
        case .filter: filterItems.first?.name.orUntitled(String(localized: "Untitled Filter")) ?? ""
        default: ""
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch selection {
        case .smart(.today): ContentUnavailableView("Nothing for today", systemImage: "star", description: Text("Todos with today’s date or an earlier deadline appear here."))
        case .smart(.logbook): ContentUnavailableView("No completed todos", systemImage: "checkmark.circle")
        case .smart(.inbox): ContentUnavailableView("Inbox is empty", systemImage: "tray", description: Text("New todos without a date or project land here."))
        case .smart(let list): ContentUnavailableView(list.titleText, systemImage: list.systemImage, description: Text("No todos here."))
        case .filter: ContentUnavailableView("Nothing matches", systemImage: "line.3.horizontal.decrease.circle", description: Text("Todos that fit this filter appear here."))
        default: ContentUnavailableView("No todos yet", systemImage: "checklist", description: Text("Add one above."))
        }
    }
}

/// Done/total subtasks per parent todo.
struct SubtaskProgress {
    private var counts: [String: (done: Int, total: Int)] = [:]

    init(_ subtasks: [TodoItem]) {
        for s in subtasks {
            guard let p = s.parentID else { continue }
            var c = counts[p] ?? (0, 0)
            c.total += 1
            if !s.isOpen { c.done += 1 }
            counts[p] = c
        }
    }

    subscript(_ id: String) -> (done: Int, total: Int)? { counts[id] }
}

/// The "New todo" field. Understands quick-add text (`tomorrow 5pm !high #tag @project`) and shows
/// what it recognised as chips; tapping a chip's × keeps those words in the title instead.
/// Return adds the todo and keeps the field focused for the next one.
struct NewTodoField: View {
    let context: ListSelection
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var title = ""
    @State private var ignoring: Set<String> = []
    @FocusState private var focused: Bool

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(title)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "plus.circle.fill").foregroundStyle(.tint).imageScale(.large).accessibilityHidden(true)
                TextField("New todo", text: $title)
                    .focused($focused)
                    .onSubmit {
                        // Keep the keyboard up for the next todo; Return on an empty field lets it go.
                        if model.createTodo(title: title, in: context, parse: parse) != nil {
                            title = ""
                            ignoring = []
                            focused = true
                        } else {
                            focused = false
                        }
                    }
                    .submitLabel(.done)
            }
            if !parse.tokens.isEmpty {
                QuickAddChips(result: parse) { texts in
                    ignoring.formUnion(texts.map { $0.lowercased() })
                }
                .padding(.leading, 30)
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.15), value: parse.tokens.isEmpty)
        .onChange(of: title) { if title.isEmpty { ignoring = [] } }
        .onChange(of: shell.focusNewTodo) { focused = true }
        // Opening a todo pushes a screen without making this list disappear, and the field
        // would take focus back (keyboard up) on return. Let go of focus on any navigation.
        .onChange(of: shell.paths) { focused = false }
        .onChange(of: shell.detail) { focused = false }
        .onDisappear { focused = false }
    }
}

/// A todo row that opens the todo, with swipe actions, a context menu and drag to projects.
struct TodoLinkRow: View {
    let todo: TodoItem
    let projectTitle: String?
    let today: LocalDate
    var subtasks: (done: Int, total: Int)?
    /// Search words to highlight.
    var highlight: SearchQuery?
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ItemLink(item: .todo(todo.recordID)) {
            TodoRow(todo: todo, projectTitle: projectTitle, today: today, subtasks: subtasks, highlight: highlight)
        }
        #if os(macOS)
        // Dragging reorders within the list and can drop on a project or smart list in the sidebar.
        .itemProvider { NSItemProvider(object: DragPayload.todo(todo.recordID) as NSString) }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            withAnimation(.snappy(duration: 0.2)) { shell.expandedTodo = todo.recordID }
        })
        #endif
        .swipeActions(edge: .leading) {
            Button(todo.isOpen ? "Complete" : "Reopen", systemImage: todo.isOpen ? "checkmark" : "arrow.uturn.backward") {
                model.toggleDone(todo.recordID, undoManager: undoManager)
            }
            .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            Button("When", systemImage: "calendar") { shell.scheduling = todo.recordID }
                .tint(.orange)
        }
        .contextMenu { TodoMenuItems(todoID: todo.recordID, onDelete: delete) }
    }

    private func delete() {
        if shell.detail == .todo(todo.recordID) { shell.detail = nil }
        if shell.expandedTodo == todo.recordID { shell.expandedTodo = nil }
        model.trashTodo(todo.recordID)
    }
}

/// The todo actions shared by the context menu and the Mac "Todo" menu.
struct TodoMenuItems: View {
    let todoID: String
    var onDelete: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query private var items: [TodoItem]

    init(todoID: String, onDelete: (() -> Void)? = nil) {
        self.todoID = todoID
        self.onDelete = onDelete
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        let isOpen = items.first?.isOpen ?? true
        Button(isOpen ? "Complete" : "Reopen", systemImage: isOpen ? "checkmark.circle" : "circle") {
            model.toggleDone(todoID, undoManager: undoManager)
        }
        Menu("When", systemImage: "calendar") {
            WhenMenuItems { model.schedule(todoID, $0) }
        }
        if let todo = items.first, todo.parentID == nil {
            Menu("Repeat", systemImage: "repeat") {
                RepeatMenuItems(current: model.repeatRule(of: todo)) { model.setRepeat(todoID, $0) }
            }
        }
        Menu("Priority", systemImage: "exclamationmark") {
            ForEach(Priority.allCases.reversed(), id: \.self) { p in
                Toggle(isOn: Binding(get: { items.first?.priority == p }, set: { _ in model.update(Todo.self, id: todoID) { $0.priority = p } })) {
                    Text(p.label)
                }
            }
        }
        Menu("Move to Project", systemImage: "folder") {
            Button("No Project") { model.update(Todo.self, id: todoID) { $0.project = nil } }
            ForEach(projects.sortedByOrder()) { p in
                Button(p.title.orUntitled(String(localized: "Untitled Project"))) {
                    model.update(Todo.self, id: todoID) { $0.project = p.recordID }
                }
            }
        }
        CopyLinkButton(item: .todo(todoID))
        if let onDelete {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

/// Today · Tomorrow · This Weekend · Next Week · Someday · Clear.
struct WhenMenuItems: View {
    let choose: (ScheduleChoice) -> Void

    var body: some View {
        Button("Today", systemImage: "star") { choose(.today) }
        Button("Tomorrow", systemImage: "sunrise") { choose(.tomorrow) }
        Button("This Weekend", systemImage: "sofa") { choose(.weekend) }
        Button("Next Week", systemImage: "calendar.badge.clock") { choose(.nextWeek) }
        Button("Someday", systemImage: "archivebox") { choose(.someday) }
        Divider()
        Button("Clear Date", systemImage: "xmark.circle") { choose(.clear) }
    }
}

/// One todo: checkbox, title, and a line of details (project, dates, priority, subtasks, tags).
struct TodoRow: View {
    let todo: TodoItem
    var projectTitle: String?
    var today = LocalDate.today()
    var subtasks: (done: Int, total: Int)?
    var highlight: SearchQuery?
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A todo completed a moment ago shows as done while it lingers.
        let done = !todo.isOpen
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                model.toggleDone(todo.recordID, undoManager: undoManager)
            } label: {
                Image(systemName: checkSymbol)
                    .font(.title3)
                    .foregroundStyle(done ? model.appearance.accentColor : (todo.priority == .none ? Color.secondary : todo.priority.color))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, options: reduceMotion ? .speed(0) : .default, value: done)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(done ? Text("Mark “\(todo.title.orUntitled())” as not done") : Text("Mark “\(todo.title.orUntitled())” as done"))
            .sensoryFeedback(.success, trigger: done) { old, new in !old && new }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if todo.priority != .none {
                        Text(todo.priority.marks).foregroundStyle(todo.priority.color).fontWeight(.bold)
                    }
                    HighlightedText(todo.title.orUntitled(), query: highlight)
                        .strikethrough(done)
                        .foregroundStyle(done ? .secondary : .primary)
                    if model.hasUnseenConflict(RecordPath(.todo, todo.recordID)) {
                        ConflictBadge()
                    }
                }
                if let highlight, !highlight.hasMatch(in: todo.title), let snippet = highlight.snippet(in: todo.notes) {
                    HighlightedText(segments: snippet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if !details.isEmpty {
                    // At the largest text sizes the details wrap instead of being cut off.
                    let large = typeSize.isAccessibilitySize
                    let layout = large ? AnyLayout(FlowLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    layout { ForEach(details.indices, id: \.self) { details[$0] } }
                        .labelStyle(CompactLabelStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(large ? nil : 1)
                }
            }
            // Read as one sentence: symbols and colours say the rest to the eye only.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spokenText))
            Spacer(minLength: 0)
            if todo.hasReminders && todo.isOpen {
                Image(systemName: "bell.fill").font(.caption2).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            if !todo.notes.isEmpty {
                Image(systemName: "note.text").font(.caption).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .opacity(done && model.lingering.contains(todo.recordID) ? 0.6 : 1)
        .animation(.snappy(duration: 0.25), value: done)
    }

    private var checkSymbol: String {
        switch todo.status {
        case .todo: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        case .cancelled: "xmark.circle.fill"
        }
    }

    private var spokenText: String {
        var parts = [todo.title.orUntitled()]
        switch todo.status {
        case .todo: break
        case .inProgress: parts.append(String(localized: "In progress"))
        case .done: parts.append(String(localized: "Done"))
        case .cancelled: parts.append(String(localized: "Cancelled"))
        }
        if todo.priority != .none { parts.append(todo.priority.title) }
        if let projectTitle { parts.append(String(localized: "Project \(projectTitle.orUntitled(String(localized: "Untitled Project")))")) }
        if let start = todo.startDate, start.day > today || start.time != nil { parts.append(start.displayText) }
        if let deadline = todo.deadlineDate {
            parts.append(todo.isOverdue(today: today) ? String(localized: "Overdue, was due \(deadline.displayText)")
                                                      : String(localized: "Due \(deadline.displayText)"))
        }
        if todo.someday && todo.isOpen { parts.append(String(localized: "Someday")) }
        if todo.repeats { parts.append(String(localized: "Repeats")) }
        if let subtasks, subtasks.total > 0 { parts.append(String(localized: "\(subtasks.done) of \(subtasks.total) subtasks done")) }
        if todo.hasReminders && todo.isOpen { parts.append(String(localized: "Has reminders")) }
        if !todo.notes.isEmpty { parts.append(String(localized: "Has notes")) }
        if !todo.tags.isEmpty { parts.append(String(localized: "Tags: \(todo.tags.joined(separator: ", "))")) }
        if model.hasUnseenConflict(RecordPath(.todo, todo.recordID)) { parts.append(String(localized: "Edited on two devices")) }
        return parts.joined(separator: ", ")
    }

    private var details: [AnyView] {
        var out: [AnyView] = []
        if let projectTitle {
            out.append(AnyView(Label(projectTitle.orUntitled(String(localized: "Untitled Project")), systemImage: "folder")))
        }
        if let start = todo.startDate, start.day > today || start.time != nil {
            out.append(AnyView(Label(start.displayText, systemImage: "calendar")))
        }
        if let deadline = todo.deadlineDate {
            out.append(AnyView(
                Label(deadline.displayText, systemImage: "flag")
                    .foregroundStyle(todo.isOverdue(today: today) ? Color.red : Color.secondary)
            ))
        }
        if todo.someday && todo.isOpen {
            out.append(AnyView(Label("Someday", systemImage: "archivebox")))
        }
        if todo.repeats {
            out.append(AnyView(Image(systemName: "repeat")))
        }
        if let subtasks, subtasks.total > 0 {
            out.append(AnyView(Label("\(subtasks.done)/\(subtasks.total)", systemImage: "checklist")))
        }
        if !todo.tags.isEmpty {
            out.append(AnyView(Text(todo.tags.map { "#\($0)" }.joined(separator: " "))))
        }
        return out
    }
}

/// Project title, notes and deadline above its todos.
struct ProjectHeader: View {
    let projectID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [ProjectItem]
    @Query(filter: #Predicate<AreaItem> { $0.deletedAt == nil }) private var areas: [AreaItem]

    init(projectID: String) {
        self.projectID = projectID
        _items = Query(filter: #Predicate<ProjectItem> { $0.recordID == projectID })
    }

    var body: some View {
        if let project = items.first {
            Section {
                DraftText(value: project.title, prompt: "Project name") { new in
                    model.update(Project.self, id: projectID) { $0.title = new }
                }
                .font(.title2.bold())
                DraftText(value: project.notes, prompt: "Notes", style: .multiline) { new in
                    model.update(Project.self, id: projectID) { $0.body = new }
                }
                .foregroundStyle(.secondary)
                PlanDateField(label: "Deadline", systemImage: "flag", value: project.deadline.flatMap(PlanDate.init)) { new in
                    model.update(Project.self, id: projectID) { $0.deadline = new }
                }
                if !areas.isEmpty {
                    Picker(selection: Binding(
                        // An area that was deleted counts as none.
                        get: { areas.contains { $0.recordID == project.areaID } ? project.areaID : nil },
                        set: { model.move(project: projectID, toArea: $0) }
                    )) {
                        Text("None").tag(String?.none)
                        ForEach(areas.sortedByOrder()) { Text($0.name.orUntitled(String(localized: "Untitled Area"))).tag(Optional($0.recordID)) }
                    } label: {
                        Label("Area", systemImage: "square.grid.2x2")
                    }
                }
            }
            .id(projectID)
        }
    }
}

/// Icon and title close together (a List otherwise aligns label icons in a wide column).
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}
