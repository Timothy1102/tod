import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The todo actions of a right-click or long press. They act on every todo chosen together, if this is one of them.
struct TodoMenuItems: View {
    let todoID: String
    @Environment(ShellState.self) private var shell

    var body: some View {
        let ids = shell.targets(at: .todo(todoID)).compactMap { if case .todo(let id) = $0 { id } else { nil } }
        TodoActions(ids: ids, anchor: todoID)
    }
}

/// Every action on some todos, for a menu. What only makes sense for one is left out for several.
struct TodoActions: View {
    let ids: [String]
    /// The one a popover points at.
    let anchor: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @Query private var items: [TodoItem]

    init(ids: [String], anchor: String) {
        self.ids = ids
        self.anchor = anchor
        _items = Query(filter: #Predicate<TodoItem> { ids.contains($0.recordID) })
    }

    var body: some View {
        let single = items.count == 1 ? items.first : nil
        let isOpen = items.isEmpty || items.contains(where: \.isOpen)
        if let single, shell.openItem != .todo(single.recordID) {
            Button("Open", systemImage: "arrow.up.forward.square") { shell.open(.todo(single.recordID)) }
                .keyboardShortcut(.return, modifiers: [])
            Divider()
        }
        Button(isOpen ? "Complete" : "Reopen", systemImage: isOpen ? "checkmark.circle" : "circle") {
            model.toggleDone(ids, undoManager: undoManager)
        }
        .keyboardShortcut(.return, modifiers: .command)
        Menu("Status", systemImage: "circle.lefthalf.filled") {
            StatusMenuItems(current: single?.status) { model.setStatus(ids, $0, undoManager: undoManager) }
        }
        Menu("When", systemImage: "calendar") {
            WhenMenuItems { model.schedule(ids, $0, undoManager: undoManager) } pickDate: {
                shell.scheduling = .init(todos: ids, anchor: anchor)
            }
        }
        Menu("Deadline", systemImage: "flag") {
            DeadlineMenuItems(hasDeadline: items.contains { $0.deadline != nil }) { model.moveDeadline(ids, to: $0, undoManager: undoManager) }
        }
        if let single, single.parentID == nil {
            Menu("Repeat", systemImage: "repeat") {
                RepeatMenuItems(current: model.repeatRule(of: single)) { model.setRepeat(single.recordID, $0) }
            }
        }
        Menu("Priority", systemImage: "exclamationmark") { PriorityMenuItems(items: items) }
        Menu("Move to Project", systemImage: "folder") { ProjectMenuItems(items: items) }
        Menu("Tags", systemImage: "tag") { TagMenuItems(items: items) }
        SectionMenu(items: items)
        if let single {
            Divider()
            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateTodo(single.recordID, shell: shell, undoManager: undoManager) }
                .keyboardShortcut("d")
            CopyLinkButton(item: .todo(single.recordID))
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            let items = ids.map(DetailItem.todo)
            shell.close(items)
            model.trash(items, undoManager: undoManager)
        }
        .keyboardShortcut(.delete, modifiers: .command)
    }
}

/// None · Low · Medium · High, with a tick at what they all have.
struct PriorityMenuItems: View {
    let items: [TodoItem]
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ForEach(Priority.allCases.reversed(), id: \.self) { p in
            Toggle(isOn: Binding(get: { !items.isEmpty && items.allSatisfy { $0.priority == p } }, set: { _ in
                model.edit(items.map(\.recordID), String(localized: "Change Priority"), undoManager) { $0.priority = p }
            })) { Text(p.label) }
        }
    }
}

/// The projects, with a tick at the one they are all in.
struct ProjectMenuItems: View {
    let items: [TodoItem]
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]

    var body: some View {
        item(nil, String(localized: "No Project"))
        ForEach(projects.offered(with: items.first?.projectID)) { p in
            item(p.recordID, p.title.orUntitled(String(localized: "Untitled Project")))
        }
    }

    private func item(_ id: String?, _ title: String) -> some View {
        Toggle(title, isOn: Binding(get: { !items.isEmpty && items.allSatisfy { $0.projectID == id } }, set: { _ in
            model.edit(items.map(\.recordID), String(localized: "Move to Project"), undoManager) { $0.project = id }
        }))
    }
}

/// "Move to Section": the board's sections and "Other". Not there until a section exists.
struct SectionMenu: View {
    let items: [TodoItem]
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<BoardSectionItem> { $0.deletedAt == nil }) private var sections: [BoardSectionItem]

    var body: some View {
        if !sections.isEmpty {
            Menu("Move to Section", systemImage: "rectangle.split.1x2") {
                let known = Set(sections.map(\.recordID))
                ForEach(sections.sortedByOrder()) { s in
                    toggle(s.name.orUntitled(String(localized: "Untitled Section")), isOn: { $0.sectionID == s.recordID }, to: s.recordID)
                }
                toggle(String(localized: "Other"), isOn: { $0.sectionID.map { !known.contains($0) } ?? true }, to: nil)
            }
        }
    }

    private func toggle(_ title: String, isOn: @escaping (TodoItem) -> Bool, to section: String?) -> some View {
        Toggle(title, isOn: Binding(get: { !items.isEmpty && items.allSatisfy(isOn) }, set: { _ in
            model.move(items.map(\.recordID), toSection: section, undoManager: undoManager)
        }))
    }
}

/// The tags in use, most used first, with a tick at those they all have.
struct TagMenuItems: View {
    let items: [TodoItem]
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    // The menu bar popup has no prompts.
    @Environment(PromptState.self) private var prompts: PromptState?

    var body: some View {
        let ids = items.map(\.recordID)
        let tags = model.stats.tags.sorted { $0.notes + $0.todos > $1.notes + $1.todos }.prefix(30)
        ForEach(tags) { tag in
            let key = tag.name.lowercased()
            Toggle("#\(tag.name)", isOn: Binding(
                get: { !items.isEmpty && items.allSatisfy { $0.tagNames.contains { $0.lowercased() == key } } },
                set: { _ in model.toggleTag(tag.name, on: ids, undoManager: undoManager) }
            ))
        }
        if let prompts {
            if !tags.isEmpty { Divider() }
            Button("New Tag…", systemImage: "plus") {
                prompts.name = NamePrompt(title: "New Tag", confirm: "Add") { name in
                    model.edit(ids, String(localized: "Change Tags"), undoManager) { $0.tags = TagList.normalized($0.tags + [name]) }
                }
            }
        }
    }
}

/// Today · Tomorrow · This Weekend · Next Week · Someday · Pick a Date… · Clear.
struct WhenMenuItems: View {
    let choose: (ScheduleChoice) -> Void
    var pickDate: (() -> Void)?

    init(choose: @escaping (ScheduleChoice) -> Void, pickDate: (() -> Void)? = nil) {
        self.choose = choose
        self.pickDate = pickDate
    }

    var body: some View {
        Button("Today", systemImage: "star") { choose(.today) }.keyboardShortcut("t")
        Button("Tomorrow", systemImage: "sunrise") { choose(.tomorrow) }.keyboardShortcut("t", modifiers: [.command, .option])
        Button("This Weekend", systemImage: "sofa") { choose(.weekend) }
        Button("Next Week", systemImage: "calendar.badge.clock") { choose(.nextWeek) }
        Button("Someday", systemImage: SmartList.someday.systemImage) { choose(.someday) }.keyboardShortcut("s", modifiers: [.command, .option])
        if let pickDate { Button("Pick a Date…", systemImage: "calendar", action: pickDate) }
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

extension [ProjectItem] {
    /// What a todo can be moved to, in the order of the sidebar: the open projects, and a closed one it is already in.
    @MainActor
    func offered(with current: String? = nil) -> [ProjectItem] {
        filter { $0.isOpen || $0.recordID == current }.sortedByOrder()
    }
}

extension View {
    /// The menu of a row or card, and on the Mac the popover of its "Pick a Date…".
    func todoMenu(_ todo: TodoItem, showsPopover: Bool = true) -> some View {
        modifier(TodoMenu(todo: todo, showsPopover: showsPopover))
    }
}

private struct TodoMenu: ViewModifier {
    let todo: TodoItem
    let showsPopover: Bool

    func body(content: Content) -> some View {
        content
            .contextMenu { TodoMenuItems(todoID: todo.recordID) }
            .pickDatePopover(todo, isOn: showsPopover)
    }
}

extension View {
    @ViewBuilder
    func pickDatePopover(_ todo: TodoItem, isOn: Bool = true) -> some View {
        #if os(macOS)
        modifier(PicksDate(todo: todo, isOn: isOn))
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The popover of "Pick a Date…", at the row or card it was chosen on.
private struct PicksDate: ViewModifier {
    let todo: TodoItem
    let isOn: Bool
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        let id = todo.recordID
        content.popover(isPresented: Binding(
            // An open todo shows it in its own details.
            get: { isOn && shell.scheduling?.anchor == id && shell.openItem != .todo(id) },
            set: { if !$0, shell.scheduling?.anchor == id { shell.scheduling = nil } }
        ), arrowEdge: .bottom) {
            let ids = shell.scheduling?.todos ?? [id]
            PlanDatePopover(value: todo.startDate, someday: todo.someday) { new in
                model.edit(ids, String(localized: "Change Date"), undoManager) { $0.start = new; $0.someday = false }
            } onSomeday: {
                model.schedule(ids, .someday, undoManager: undoManager)
            }
        }
    }
}

/// "3 selected", with what can be done to all of them.
struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @State private var picksDate = false

    var body: some View {
        let items = shell.targets, todos = shell.targetTodos
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Text("\(items.count) selected").monospacedDigit().foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                if todos.count == items.count { TodoBar(ids: todos, picksDate: $picksDate) } else if todos.isEmpty { NoteBar(ids: noteIDs(items)) }
                Button("Delete", systemImage: "trash") {
                    shell.close(items)
                    model.trash(items, undoManager: undoManager)
                }
                .help("Delete (⌫)")
                Button("Clear Selection", systemImage: "xmark") { shell.clearChosen() }
                    .help("Clear the selection (Esc)")
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(.bar)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func noteIDs(_ items: [DetailItem]) -> [String] { items.compactMap { if case .note(let id) = $0 { id } else { nil } } }

    private struct TodoBar: View {
        let ids: [String]
        @Binding var picksDate: Bool
        @Environment(AppModel.self) private var model
        @Environment(\.undoManager) private var undoManager
        @Query private var items: [TodoItem]

        init(ids: [String], picksDate: Binding<Bool>) {
            self.ids = ids
            _picksDate = picksDate
            _items = Query(filter: #Predicate<TodoItem> { ids.contains($0.recordID) })
        }

        var body: some View {
            Button("Complete", systemImage: "checkmark.circle") { model.toggleDone(ids, undoManager: undoManager) }
                .help("Complete (⌘↩)")
            Menu("When", systemImage: "calendar") {
                WhenMenuItems { model.schedule(ids, $0, undoManager: undoManager) } pickDate: { picksDate = true }
            }
            .help("When")
            .fixedSize()
            .popover(isPresented: $picksDate, arrowEdge: .top) {
                PlanDatePopover(value: nil, someday: false) { new in
                    model.edit(ids, String(localized: "Change Date"), undoManager) { $0.start = new; $0.someday = false }
                } onSomeday: {
                    model.schedule(ids, .someday, undoManager: undoManager)
                }
            }
            Menu("Priority", systemImage: "exclamationmark") { PriorityMenuItems(items: items) }.help("Priority").fixedSize()
            Menu("Move to Project", systemImage: "folder") { ProjectMenuItems(items: items) }.help("Move to a project").fixedSize()
            Menu("Tags", systemImage: "tag") { TagMenuItems(items: items) }.help("Tags").fixedSize()
        }
    }

    private struct NoteBar: View {
        let ids: [String]
        @Environment(AppModel.self) private var model
        @Environment(ShellState.self) private var shell

        var body: some View {
            Menu("Move to Folder", systemImage: "folder") { FolderMenuItems(noteIDs: ids) }.help("Move to a folder").fixedSize()
            Button("Archive", systemImage: "archivebox") {
                shell.close(ids.map(DetailItem.note))
                for id in ids { model.setArchived(id, true) }
            }
            .help("Archive")
        }
    }
}
#endif
