import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The list layout: a "New todo" field, the open todos in sections, and completed ones at the end.
struct TodoListContent: View {
    let data: TodoScreenData
    /// Every top-level todo, for the progress of the projects shown as sections.
    let allTodos: [TodoItem]
    /// The iPhone Today screen also shows pinned notes.
    var showsPinnedNotes = false

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && $0.pinned && !$0.archived }, sort: \NoteItem.updated, order: .reverse)
    private var pinnedNotes: [NoteItem]

    private var selection: ListSelection { data.selection }

    var body: some View {
        let open = data.todos.open, completed = data.todos.completed
        ItemList {
            if case .project(let id) = selection {
                ProjectHeader(projectID: id)
            }
            if hasNewTodoField {
                Section {
                    NewTodoField(context: selection, finish: data.fitQuickFilters)
                }
            }
            ForEach(groups, id: \.key) { group in
                Section {
                    ForEach(group.todos) { row($0) }
                        .onMove(perform: data.isManual ? { move(group.todos, $0, $1) } : nil)
                    if group.todos.isEmpty, case .project(let id?) = group.key {
                        Text(allTodos.contains { $0.projectID == id } ? "Everything is done" : "No todos yet").foregroundStyle(.secondary)
                    }
                } header: {
                    header(group.key)
                }
            }
            if !completed.isEmpty && offersCompleted {
                Section {
                    if showsCompleted {
                        ForEach(completed) { row($0) }
                    }
                } header: {
                    Button {
                        withAnimation { model.views[selection].showsCompleted = !showsCompleted }
                    } label: {
                        Label(showsCompleted ? "Hide Completed" : "Show \(completed.count) Completed",
                              systemImage: showsCompleted ? "chevron.down" : "chevron.right")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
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
            guard !NSApp.isTyping, let id = shell.currentTodo, shell.expandedTodo != id else { return .ignored }
            withAnimation(.snappy(duration: 0.2)) { shell.expandedTodo = id }
            return .handled
        }
        .onChange(of: shell.currentTodo) { _, new in
            if let expanded = shell.expandedTodo, new != expanded {
                withAnimation(.snappy(duration: 0.2)) { shell.expandedTodo = nil }
            }
        }
        #endif
        .overlay {
            if open.isEmpty && (completed.isEmpty || !offersCompleted) && !(showsPinnedNotes && !pinnedNotes.isEmpty)
                && data.projectID == nil && groups.isEmpty {
                emptyState.allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.25), value: open.map(\.recordID))
        .animation(.snappy(duration: 0.25), value: data.options)
    }

    @ViewBuilder
    private func row(_ todo: TodoItem) -> some View {
        let project = data.grouping == .project && todo.isOpen ? nil : data.projectTitle(todo)
        #if os(macOS)
        if shell.expandedTodo == todo.recordID {
            TodoInlineEditor(todoID: todo.recordID)
                .tag(DetailItem.todo(todo.recordID))
        } else {
            TodoLinkRow(todo: todo, projectTitle: project, today: data.today, subtasks: data.subtasks[todo.recordID])
        }
        #else
        TodoLinkRow(todo: todo, projectTitle: project, today: data.today, subtasks: data.subtasks[todo.recordID])
        #endif
    }

    // MARK: Sections

    private var groups: [(key: TodoGroupKey, todos: [TodoItem])] {
        if selection == .smart(.upcoming), data.grouping == .date { return data.todos.groupsByNextDay(after: data.today) }
        let groups = data.todos.groups(by: data.grouping, projects: data.projects, today: data.today, statusBefore: model.statusBefore)
        guard data.grouping == .project, !data.areaProjects.isEmpty, !data.options.isFiltering else { return groups }
        // An area shows all its projects, also those without open todos.
        let todos = Dictionary(groups.map { ($0.key, $0.todos) }, uniquingKeysWith: { a, _ in a })
        return data.areaProjects.map { (.project($0.recordID), todos[.project($0.recordID)] ?? []) }
    }

    @ViewBuilder
    private func header(_ key: TodoGroupKey) -> some View {
        let title = key.title(projects: data.projectTitles)
        switch key {
        case .all:
            EmptyView()
        case .project(let id?):
            projectHeader(id, title)
        case .status, .priority:
            Label { Text(title) } icon: { Image(systemName: key.symbol).foregroundStyle(key.color) }
        case .range(.overdue):
            Text(title).foregroundStyle(.red)
        default:
            Text(title)
        }
    }

    /// The project's name, which opens it.
    private func projectHeader(_ id: String, _ title: String) -> some View {
        let mine = allTodos.filter { $0.projectID == id }
        let label = HStack(spacing: 6) {
            ProgressRing(done: mine.count { !$0.isOpen }, total: mine.count)
            Text(title)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        #if os(macOS)
        return Button { shell.show(.project(id)) } label: { label }.buttonStyle(.plain)
        #else
        return NavigationLink(value: Route.list(.project(id))) { label }.buttonStyle(.plain)
        #endif
    }

    private func move(_ shown: [TodoItem], _ offsets: IndexSet, _ destination: Int) {
        model.perform { try model.store.moveTodos(shown.map(\.recordID), fromOffsets: offsets, toOffset: destination) }
    }

    // MARK: Completed

    /// A project offers its completed todos; a filter that includes them shows them right away.
    /// Other lists only have them when asked for in the view options.
    private var offersCompleted: Bool {
        data.projectID != nil || data.filterIncludesCompleted || data.options.showsCompleted == true
    }

    private var showsCompleted: Bool { data.options.showsCompleted ?? data.filterIncludesCompleted }

    private var hasNewTodoField: Bool {
        if case .area = selection { return false }
        return selection != .smart(.logbook)
    }

    @ViewBuilder private var emptyState: some View {
        if data.options.isFiltering {
            ContentUnavailableView("Nothing matches", systemImage: "line.3.horizontal.decrease.circle",
                                   description: Text("Remove a filter above to see more."))
        } else {
            switch selection {
            case .smart(.today): ContentUnavailableView("Nothing for today", systemImage: "star", description: Text("Todos with today’s date or an earlier deadline appear here."))
            case .smart(.logbook): ContentUnavailableView("No completed todos", systemImage: "checkmark.circle")
            case .smart(.inbox): ContentUnavailableView("Inbox is empty", systemImage: "tray", description: Text("New todos without a date or project land here."))
            case .smart(let list): ContentUnavailableView(list.titleText, systemImage: list.systemImage, description: Text("No todos here."))
            case .filter: ContentUnavailableView("Nothing matches", systemImage: "line.3.horizontal.decrease.circle", description: Text("Todos that fit this filter appear here."))
            case .area: ContentUnavailableView("No projects in this area", systemImage: "square.grid.2x2", description: Text("Add one with +, or move a project here from its menu."))
            default: ContentUnavailableView("No todos yet", systemImage: "checklist", description: Text("Add one above."))
            }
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
/// A description field appears under it while you type. Return adds the todo and keeps the field
/// focused for the next one.
struct NewTodoField: View {
    let context: ListSelection
    /// What the todo still needs to belong where it is added.
    var finish: (inout Todo) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var title = ""
    @State private var notes = ""
    @State private var ignoring: Set<String> = []
    @FocusState private var focused: Field?

    private enum Field { case title, notes }

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(title)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "plus.circle.fill").foregroundStyle(.tint).imageScale(.large).accessibilityHidden(true)
                TextField("New todo", text: $title)
                    .focused($focused, equals: .title)
                    .onSubmit { add(parse) }
                    .submitLabel(.done)
            }
            if focused != nil || !title.isEmpty || !notes.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    TextField("Description", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.callout)
                        .focused($focused, equals: .notes)
                        .onSubmit { add(parse) }
                    #if os(iOS)
                    // Return starts a new line in the description, so it needs its own way to add.
                    if focused == .notes {
                        Button("Add") { add(parse) }
                            .buttonStyle(.borderless)
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    #endif
                }
                .padding(.leading, 30)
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
        .onChange(of: shell.focusNewTodo) { focused = .title }
        #if os(iOS)
        // Opening a todo pushes a screen without making this list disappear, and the field
        // would take focus back (keyboard up) on return. Let go of focus on any navigation.
        // Not on the Mac: clicking a todo gives the list the focus, and this would take it away again,
        // leaving the arrow keys without effect.
        .onChange(of: shell.paths) { focused = nil }
        .onChange(of: shell.detail) { focused = nil }
        #endif
        .onDisappear { focused = nil }
    }

    /// Keeps the keyboard up for the next todo; Return on empty fields lets it go.
    private func add(_ parse: QuickAddResult) {
        if model.createTodo(title: title, in: context, parse: parse, notes: notes, finish: finish) != nil {
            title = ""
            notes = ""
            ignoring = []
            focused = .title
        } else {
            // A description alone stays, waiting for its title.
            focused = notes.isEmpty ? nil : .title
        }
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
            TodoRow(todo: todo, projectTitle: projectTitle, today: today, subtasks: subtasks, highlight: highlight, open: open)
        }
        #if os(macOS)
        // Dragging reorders within the list and can drop on a project or smart list in the sidebar.
        .itemProvider { NSItemProvider(object: DragPayload.todo(todo.recordID) as NSString) }
        #endif
        .swipeActions(edge: .leading) {
            Button(todo.isOpen ? "Complete" : "Reopen", systemImage: todo.isOpen ? "checkmark" : "arrow.uturn.backward") {
                model.toggleDone(todo.recordID, undoManager: undoManager)
            }
            .tint(model.appearance.accentColor)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            Button("When", systemImage: "calendar") { shell.scheduling = todo.recordID }
                .tint(.orange)
        }
        .contextMenu { TodoMenuItems(todoID: todo.recordID, onDelete: delete) }
    }

    /// What a click does besides highlighting the row. Elsewhere the row itself opens the todo.
    private var open: (() -> Void)? {
        shell.opensTodosInDialog ? { shell.open(.todo(todo.recordID)) } : nil
    }

    private func delete() {
        shell.close(todo: todo.recordID)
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
        Menu("Status", systemImage: "circle.lefthalf.filled") {
            StatusMenuItems(current: items.first?.status) { model.setStatus(todoID, $0, undoManager: undoManager) }
        }
        Menu("When", systemImage: "calendar") {
            WhenMenuItems { model.schedule(todoID, $0) }
        }
        Menu("Deadline", systemImage: "flag") {
            DeadlineMenuItems(hasDeadline: items.first?.deadline != nil) { model.moveDeadline(todoID, to: $0, undoManager: undoManager) }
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

/// Today · Tomorrow · This Weekend · Next Week · Remove.
struct DeadlineMenuItems: View {
    let hasDeadline: Bool
    let choose: (LocalDate?) -> Void

    var body: some View {
        let today = LocalDate.today()
        Button("Today") { choose(today) }
        Button("Tomorrow") { choose(today.adding(days: 1)) }
        if case .day(let day) = ScheduleChoice.weekend { Button("This Weekend") { choose(day) } }
        if case .day(let day) = ScheduleChoice.nextWeek { Button("Next Week") { choose(day) } }
        if hasDeadline {
            Divider()
            Button("Remove Deadline", systemImage: "xmark.circle") { choose(nil) }
        }
    }
}

/// One todo: checkbox, title, and a line of details (project, dates, priority, subtasks, tags).
struct TodoRow: View {
    let todo: TodoItem
    var projectTitle: String?
    var today = LocalDate.today()
    var subtasks: (done: Int, total: Int)?
    var highlight: SearchQuery?
    /// Called on a click beside the checkbox.
    var open: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // A todo completed a moment ago shows as done while it lingers.
        let done = !todo.isOpen
        let facts = TodoFacts(todo: todo, projectTitle: projectTitle, today: today, subtasks: subtasks)
        let details = facts.labels
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            TodoCheckbox(todo: todo)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if todo.priority != .none {
                            Text(todo.priority.marks).modifier(ReadableOnSelection(style: todo.priority.color)).fontWeight(.bold)
                        }
                        HighlightedText(todo.title.orUntitled(), query: highlight)
                            .strikethrough(done)
                            .foregroundStyle(done ? .secondary : .primary)
                        if model.hasUnseenConflict(RecordPath(.todo, todo.recordID)) {
                            ConflictBadge()
                        }
                    }
                    if let highlight, !highlight.hasMatch(in: todo.title), let snippet = highlight.snippet(in: todo.notes) ?? highlight.snippet(in: todo.commentText) {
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
                .accessibilityLabel(Text(facts.spoken(model)))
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
            .modifier(OpensOnClick(open: open))
        }
        .opacity(done && model.lingering.contains(todo.recordID) ? 0.6 : 1)
        .animation(.snappy(duration: 0.25), value: done)
    }
}

/// Opens a row's todo on a click, next to the list's own handling, which highlights the row.
/// Not on the whole row: a click on the checkbox would open the todo too.
private struct OpensOnClick: ViewModifier {
    let open: (() -> Void)?

    func body(content: Content) -> some View {
        if let open {
            content
                .contentShape(RowArea())
                .simultaneousGesture(TapGesture().onEnded(open))
                .accessibilityAction(.default, open)
        } else {
            content
        }
    }

    /// Reaches over the list's margins above, below and after the text, so that no part of the row only highlights it.
    private struct RowArea: Shape {
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY - 8, width: rect.width + 16, height: rect.height + 16))
        }
    }
}

/// The round checkbox: coloured by priority, half full while in progress.
struct TodoCheckbox: View {
    let todo: TodoItem
    var font = Font.title3
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let done = !todo.isOpen
        let color = done ? model.appearance.accentColor : (todo.priority == .none ? Color.secondary : todo.priority.color)
        Button {
            model.toggleDone(todo.recordID, undoManager: undoManager)
        } label: {
            Image(systemName: todo.status.symbol)
                .font(font)
                .modifier(ReadableOnSelection(style: color))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, options: reduceMotion ? .speed(0) : .default, value: done)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(done ? Text("Mark “\(todo.title.orUntitled())” as not done") : Text("Mark “\(todo.title.orUntitled())” as done"))
        .sensoryFeedback(.success, trigger: done) { old, new in !old && new }
    }
}

/// What is known about a todo besides its title, as small labels and as a sentence for VoiceOver.
struct TodoFacts {
    let todo: TodoItem
    var projectTitle: String?
    let today: LocalDate
    var subtasks: (done: Int, total: Int)?
    /// A card says that a todo is planned for today; in most lists that is clear from the list.
    var marksToday = false

    @MainActor
    func spoken(_ model: AppModel) -> String {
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
        if todo.commentCount > 0 { parts.append(String(localized: "Comments: \(todo.commentCount)")) }
        if !todo.tagNames.isEmpty { parts.append(String(localized: "Tags: \(todo.tagNames.joined(separator: ", "))")) }
        if model.hasUnseenConflict(RecordPath(.todo, todo.recordID)) { parts.append(String(localized: "Edited on two devices")) }
        return parts.joined(separator: ", ")
    }

    @MainActor
    var labels: [AnyView] {
        var out: [AnyView] = []
        if marksToday, todo.isOpen, let start = todo.startDate, start.day <= today, start.time == nil {
            out.append(AnyView(Label { Text("Today") } icon: { Image(systemName: "star.fill").foregroundStyle(.yellow) }))
        }
        if let projectTitle {
            out.append(AnyView(Label(projectTitle.orUntitled(String(localized: "Untitled Project")), systemImage: "folder")))
        }
        if let start = todo.startDate, start.day > today || start.time != nil {
            out.append(AnyView(Label(start.displayText, systemImage: "calendar")))
        }
        if let deadline = todo.deadlineDate {
            out.append(AnyView(
                Label(deadline.displayText, systemImage: "flag")
                    .modifier(ReadableOnSelection(style: todo.isOverdue(today: today) ? Color.red : Color.secondary))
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
        if todo.commentCount > 0 {
            out.append(AnyView(Label("\(todo.commentCount)", systemImage: "text.bubble")))
        }
        if !todo.tagNames.isEmpty {
            out.append(AnyView(Text(todo.tagNames.map { "#\($0)" }.joined(separator: " "))))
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
