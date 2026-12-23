import NotebookCore
import NotebookData
import NotebookEditor
import NotebookShared
import SwiftData
import SwiftUI

/// What the sidebar (Mac) or a home screen (iPhone) points at.
enum ListSelection: Hashable {
    case smart(SmartList)
    case allNotes
    case folder(String)
    case project(String)
    case area(String)
    /// A saved filter.
    case filter(String)
    case tag(String)
    case archive
    /// Note templates.
    case templates
    case trash

    /// New todos created while this list is shown land in it.
    var showsTodos: Bool {
        switch self {
        case .smart, .project, .area, .filter: true
        default: false
        }
    }

    var showsNotes: Bool {
        switch self {
        case .allNotes, .folder, .archive, .templates: true
        default: false
        }
    }
}

/// A record that can be opened: a note in the detail column (Mac) or a pushed screen (iPhone), a todo in a dialog or sheet.
enum DetailItem: Hashable {
    case note(String)
    case todo(String)
}

/// iPhone navigation stack entries.
enum Route: Hashable {
    case list(ListSelection)
    case item(DetailItem)
    /// Something in Recently Deleted, to read.
    case deleted(RecordPath)
}

enum PhoneTab: Hashable {
    case today, notes, todos, search
}

/// Navigation state for one window.
@MainActor
@Observable
final class ShellState {
    // Mac
    /// The main window opens todos in a dialog, and its detail column is for notes. The menu bar popup shows both beside its list.
    let opensTodosInDialog: Bool
    var selection: ListSelection? = .smart(.today) {
        didSet {
            guard selection != oldValue else { return }
            focusedTodo = nil
            chosen = []
            deletedSelection = []
        }
    }
    var detail: DetailItem? {
        didSet {
            // An opened note takes over from the todo that was chosen or open.
            guard case .note = detail else { return }
            focusedTodo = nil
            todoSheet = nil
            deletedSelection = []
        }
    }
    /// The rows chosen in Recently Deleted. Apart from `detail` and `chosen`, so that no command for live notes and
    /// todos acts on them. On the Mac a single one shows in the detail column.
    var deletedSelection: Set<RecordPath> = [] {
        didSet {
            guard !deletedSelection.isEmpty else { return }
            detail = nil
            focusedTodo = nil
        }
    }
    /// The search field's text (Mac toolbar, iPhone Search tab).
    var searchText = "" {
        didSet { if searchText != oldValue { chosen = []; deletedSelection = [] } }
    }

    // iPhone
    var tab: PhoneTab = .today
    var paths: [PhoneTab: [Route]] = [:]
    var isQuickAddPresented = false

    /// Bumped to move keyboard focus to the "New todo" field of the visible todo list.
    var focusNewTodo = 0
    /// Mac: bumped to put the cursor in the search field (⌘F).
    var focusSearch = 0 {
        didSet { todoSheet = nil }
    }

    /// Mac: the note last read in each list, to open it again there.
    @ObservationIgnored var lastNotes: [ListSelection: DetailItem] = [:]
    /// Mac: what the search found, in order, and bumped to move the keyboard into it (↓ in the search field).
    var searchResults: [DetailItem] = []
    /// The first project it found, for when there is nothing else.
    @ObservationIgnored var foundProject: String?
    var focusResults = 0

    /// Mac: the row or card that is highlighted, by a click or the arrow keys, while its todo is not open.
    var focusedTodo: String?
    /// Mac: the cursor is in a board's or calendar's "New todo" field, which Escape closes.
    var isComposing = false
    /// Mac: the rows chosen together with ⇧- or ⌘-click. Empty while it is only one: that is `focusedTodo` or `detail`.
    private(set) var chosen: Set<DetailItem> = []
    /// The todo shown in the detail sheet (iPhone) or dialog (the Mac's main window).
    var todoSheet: String?
    /// Mac: the command palette (⌘K) is open.
    var isPaletteShown = false {
        // It would appear behind the dialog.
        didSet { if isPaletteShown { todoSheet = nil } }
    }
    /// The password for locked notes is being asked for, or chosen.
    var passwordPrompt: PasswordPrompt?
    /// The todos whose "When" is being chosen: a sheet on iPhone, a popover at one of them on the Mac.
    var scheduling: Scheduling?

    struct Scheduling: Hashable {
        let todos: [String]
        /// The one the popover points at.
        let anchor: String
    }

    /// The list on screen, for the menus and quick add.
    var visibleList: ListSelection? {
        #if os(macOS)
        return selection
        #else
        if case .list(let list)? = paths[tab]?.last { return list }
        return tab == .today ? .smart(.today) : nil
        #endif
    }

    init(opensTodosInDialog: Bool = false) {
        self.opensTodosInDialog = opensTodosInDialog
    }

    /// Mac: what is open, whether in the dialog or beside the list.
    var openItem: DetailItem? {
        if opensTodosInDialog, let todoSheet { return .todo(todoSheet) }
        return detail
    }

    /// The todo that menu commands act on and lists highlight: the open one, or the chosen row or card.
    var currentTodo: String? {
        if case .todo(let id)? = openItem { return id }
        return focusedTodo
    }

    /// Mac: the highlighted rows of a list. Where todos open in a dialog, highlighting one doesn't open it,
    /// so the arrow keys can go through them. Nothing opens while several are highlighted.
    var listSelection: Set<DetailItem> {
        get {
            guard chosen.isEmpty else { return chosen }
            let one = opensTodosInDialog ? currentTodo.map(DetailItem.todo) ?? detail : detail
            return one.map { [$0] } ?? []
        }
        set {
            chosen = newValue.count > 1 ? newValue : []
            guard newValue.count < 2 else { return }
            highlight(newValue.first)
        }
    }

    private func highlight(_ item: DetailItem?) {
        if opensTodosInDialog, case .todo(let id)? = item {
            focusedTodo = id
        } else {
            focusedTodo = nil
            detail = item
        }
    }

    /// Return in the search field opens the first result.
    func openFirstResult() {
        guard let first = searchResults.first else {
            if let project = foundProject { show(.project(project)) }
            return
        }
        listSelection = [first]
        open(first)
        focusResults += 1
    }

    /// Lets go of chosen rows that have left the list: completed, moved away.
    func keepChosen(in list: [DetailItem]) {
        guard !chosen.isEmpty else { return }
        let left = chosen.intersection(list)
        if left.count != chosen.count { listSelection = left }
    }

    /// Back to one highlighted row, or none.
    func clearChosen() { chosen = [] }

    /// What a command acts on: everything chosen together, or what is open or highlighted.
    var targets: [DetailItem] { chosen.isEmpty ? Array(listSelection) : Array(chosen) }

    /// The todos among them.
    var targetTodos: [String] {
        chosen.isEmpty ? currentTodo.map { [$0] } ?? [] : chosen.compactMap { if case .todo(let id) = $0 { id } else { nil } }
    }

    /// What the menu of one row acts on: everything chosen, if the row is part of that.
    func targets(at item: DetailItem) -> [DetailItem] { chosen.contains(item) ? Array(chosen) : [item] }

    /// Whether adding a todo to a list says where it went, if that is somewhere else. The popup's list has every todo.
    func announcesAdded(to list: ListSelection) -> Bool {
        #if os(macOS)
        opensTodosInDialog || list != .smart(.inbox)
        #else
        true
        #endif
    }

    func opensInDialog(_ item: DetailItem) -> Bool {
        if case .todo = item { opensTodosInDialog } else { false }
    }

    /// Lets go of what is being deleted, wherever it is open or chosen.
    /// - Parameter list: the rows in their order: the one after the last takes over the highlight, for the next Delete.
    func close(_ items: [DetailItem], in list: [DetailItem] = []) {
        let gone = Set(items)
        let next = listSelection.isSubset(of: gone) ? list.lastIndex(where: gone.contains).flatMap { last in
            list[(last + 1)...].first ?? list.last { !gone.contains($0) }
        } : nil
        chosen.subtract(gone)
        if let only = chosen.first, chosen.count == 1 {
            chosen = []
            highlight(only)
        }
        if let detail, gone.contains(detail) { self.detail = nil }
        if let id = todoSheet, gone.contains(.todo(id)) { todoSheet = nil }
        if let id = focusedTodo, gone.contains(.todo(id)) { focusedTodo = nil }
        if let next { highlight(next) }
    }

    func path(_ tab: PhoneTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// Opens a record. On the Mac a note goes in the detail column and a todo in a dialog (beside the list in the
    /// menu bar popup); on iPhone a note is pushed onto the current tab and a todo opens in a sheet.
    func open(_ item: DetailItem) {
        #if os(macOS)
        if opensTodosInDialog, case .todo(let id) = item { todoSheet = id } else { detail = item }
        #else
        switch item {
        case .note: paths[tab, default: []].append(.item(item))
        case .todo(let id): todoSheet = id
        }
        #endif
    }
}

extension FocusedValues {
    @Entry var shell: ShellState?
    @Entry var appModel: AppModel?
    /// The note editor in the focused window, for the Format menu.
    @Entry var editor: EditorController?
}

// MARK: - Creating records in context

extension AppModel {
    /// A new empty note in the folder (or with the tag) being shown. Returns its ID.
    @discardableResult
    func createNote(in context: ListSelection?, title: String = "", body: String = "") -> String? {
        var note = Note(title: title, body: body)
        switch context {
        case .folder(let id): note.folder = id
        case .tag(let tag): note.tags = [tag]
        default: break
        }
        do {
            try store.save(note)
            return note.id
        } catch {
            report(error)
            return nil
        }
    }

    /// A new todo from quick-add text, placed in the list being shown (Today gets today's date,
    /// a project gets the project, …). Dates, priority, tags and project typed in the text win.
    ///
    /// - Parameter notes: the description typed beside the title.
    /// - Parameter announces: says where the todo went when it is not in the list being shown.
    /// - Parameter finish: what the place it was added in still asks for (a board's column, a day, quick filters).
    @discardableResult
    func createTodo(title text: String, in context: ListSelection?, parse: QuickAddResult? = nil,
                    notes: String = "", announces: Bool = false, finish: (inout Todo) -> Void = { _ in }) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        do {
            var todo = Todo(title: text, order: try store.orderAfterLast(TodoItem.self, key: \.order))
            let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty { todo.body = notes + "\n" }
            switch context {
            case .smart(.today): todo.start = PlanDate(.today())
            case .smart(.someday): todo.someday = true
            case .project(let id): todo.project = id
            case .tag(let tag): todo.tags = [tag]
            default: break
            }
            (parse ?? quickAddParser().parse(text)).apply(to: &todo)
            // After the text, so it only fills in what was not typed.
            if case .filter(let id) = context { try store.record(SavedFilter.self, id: id)?.filter.prefill(&todo) }
            finish(&todo)
            try store.save(todo)
            if !todo.reminders.isEmpty { allowReminders() }
            if announces { announce(added: todo.id, in: context) }
            return todo.id
        } catch {
            report(error)
            return nil
        }
    }

    /// "Added to Upcoming · Show": a todo with a date or project of its own may not belong to the list it was added in.
    private func announce(added id: String, in context: ListSelection?) {
        guard let item = try? store.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.recordID == id })).first else { return }
        let today = LocalDate.today()
        let isShown: Bool = switch context {
        case .smart(let list): list.includes(item, today: today)
        case .project(let project): item.projectID == project
        case .area(let area): item.projectID.flatMap { try? store.record(Project.self, id: $0) }?.area == area
        case .tag(let tag): item.tagNames.contains { $0.lowercased() == tag.lowercased() }
        // Filled in so that the filter shows it.
        case .filter: true
        default: false
        }
        guard !isShown else { return }
        let lists: [SmartList] = [.today, .upcoming, .someday, .inbox]
        let home: ListSelection
        var name: String
        if let list = lists.first(where: { $0.includes(item, today: today) }) {
            (home, name) = (.smart(list), list.titleText)
        } else if let project = item.projectID {
            (home, name) = (.project(project), ((try? store.record(Project.self, id: project))?.title ?? "").orUntitled(String(localized: "Untitled Project")))
        } else {
            (home, name) = (.smart(.anytime), SmartList.anytime.titleText)
        }
        show(Toast(symbol: "checklist", text: String(localized: "Added to \(name)"), button: "Show") { shell in
            shell.show(home)
            #if os(macOS)
            shell.focusedTodo = id
            #endif
        })
    }

    /// A parser that knows the current projects.
    func quickAddParser(ignoring: Set<String> = []) -> QuickAddParser {
        let projects = ((try? store.context.fetch(FetchDescriptor<ProjectItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []).filter(\.isOpen)
        return QuickAddParser(projects: projects.sortedByOrder().map { .init(id: $0.recordID, title: $0.title) }, ignoring: ignoring)
    }

    func createFolder(named name: String, parent: String?) {
        perform { try store.save(Folder(name: name, parent: parent, order: try store.orderAfterLast(FolderItem.self, key: \.order))) }
    }

    @discardableResult
    func createProject(named name: String, area: String? = nil) -> String? {
        do {
            var p = Project(title: name, order: try store.orderAfterLast(ProjectItem.self, key: \.order))
            p.area = area
            try store.save(p)
            return p.id
        } catch {
            report(error)
            return nil
        }
    }

    /// Runs an index edit, showing a failure instead of throwing it at a view.
    func perform(_ edit: () throws -> Void) {
        do { try edit() } catch { report(error) }
    }

    func update<R: NotebookRecord>(_ type: R.Type, id: String, _ mutate: (inout R) -> Void) {
        perform { try store.update(type, id: id, mutate) }
    }

    func setTodoDone(_ id: String, _ done: Bool) {
        update(Todo.self, id: id) { $0.setStatus(done ? .done : .todo) }
    }
}

/// A choice in the "When" menus and the schedule sheet.
enum ScheduleChoice: Hashable {
    case day(LocalDate)
    case someday
    case clear

    static var today: ScheduleChoice { .day(.today()) }
    static var tomorrow: ScheduleChoice { .day(LocalDate.today().adding(days: 1)) }
    /// The coming Saturday (today if it is Saturday or Sunday).
    static var weekend: ScheduleChoice {
        let today = LocalDate.today()
        let wd = Calendar.current.component(.weekday, from: today.startOfDay())
        return .day(wd == 1 ? today : today.adding(days: 7 - wd))
    }
    /// Monday of next week.
    static var nextWeek: ScheduleChoice {
        let today = LocalDate.today()
        let wd = Calendar.current.component(.weekday, from: today.startOfDay())
        return .day(today.adding(days: (9 - wd) % 7 == 0 ? 7 : (9 - wd) % 7))
    }
}

extension ShellState {
    /// Goes to a list: selects it in the sidebar on the Mac, opens it on its tab on iPhone.
    func show(_ list: ListSelection) {
        #if os(macOS)
        selection = list
        detail = nil
        todoSheet = nil
        searchText = ""
        #else
        let tab: PhoneTab = list.showsTodos ? .todos : .notes
        self.tab = tab
        paths[tab] = [.list(list)]
        #endif
    }

    /// A new note in the list being shown, if it holds notes.
    func newNote(_ model: AppModel) {
        #if os(iOS)
        if let id = model.createNote(in: nil) { open(.note(id)) }
        #else
        let fits: Bool = switch selection { case .allNotes, .folder, .tag: true; default: false }
        guard let id = model.createNote(in: fits ? selection : nil) else { return }
        if !fits { selection = .allNotes }
        searchText = ""
        detail = .note(id)
        #endif
    }

    /// Puts the cursor in the "New todo" field of the list being shown, or the Inbox's.
    func newTodo() {
        #if os(iOS)
        isQuickAddPresented = true
        #else
        let fits: Bool = switch selection { case .smart(let l): l != .logbook; case .project, .tag, .filter: true; default: false }
        if !fits {
            selection = .smart(.inbox)
            detail = nil
        }
        todoSheet = nil
        searchText = ""
        // Let a newly shown list appear before asking its field for focus.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            focusNewTodo += 1
        }
        #endif
    }

    /// Shows a list, a search or quick add asked for by a link, widget or shortcut.
    /// (Notes and todos arrive through `open(_:)`.)
    func show(_ link: DeepLink) {
        switch link {
        case .list(let name):
            let list = SmartList(rawValue: name) ?? .today
            #if os(macOS)
            searchText = ""
            selection = .smart(list)
            detail = nil
            todoSheet = nil
            #else
            todoSheet = nil
            if list == .today {
                tab = .today
                paths[.today] = []
            } else {
                tab = .todos
                paths[.todos] = [.list(.smart(list))]
            }
            #endif
        case .search(let text):
            searchText = text
            #if os(macOS)
            focusSearch += 1
            #else
            todoSheet = nil
            tab = .search
            paths[.search] = []
            #endif
        case .newTodo:
            #if os(iOS)
            todoSheet = nil
            isQuickAddPresented = true
            #endif
        case .note(let id): open(.note(id))
        case .todo(let id): open(.todo(id))
        case .newNote, .daily: break  // made by the model, then opened through `open(_:)`
        }
    }
}

/// Opens what a tapped notification, a link, a widget, Spotlight or a shortcut asked for, in this window.
struct OpensRequestedItems: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    func body(content: Content) -> some View {
        content
            .onChange(of: model.pendingOpen, initial: true) { _, item in
                guard let item else { return }
                model.pendingOpen = nil
                #if os(iOS)
                // A sheet in front would hide the note pushed behind it.
                shell.isQuickAddPresented = false
                if case .note = item { shell.todoSheet = nil }
                #endif
                shell.open(item)
            }
            .onChange(of: model.pendingLink, initial: true) { _, link in
                guard let link else { return }
                model.pendingLink = nil
                shell.show(link)
            }
    }
}
