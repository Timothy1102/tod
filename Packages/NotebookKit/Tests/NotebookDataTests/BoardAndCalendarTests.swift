import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData
@testable import NotebookSync

@MainActor
@Suite("Board and calendar")
struct BoardAndCalendarTests {
    let today = LocalDate.today()

    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "board-\(UUID().uuidString)", inMemory: true))
    }

    @discardableResult
    func add(_ store: IndexStore, _ title: String, order: String = "V", _ change: (inout Todo) -> Void = { _ in }) throws -> String {
        var t = Todo(title: title)
        t.order = order
        change(&t)
        try store.save(t)
        return t.id
    }

    func todos(_ store: IndexStore) throws -> [TodoItem] { try store.context.fetch(FetchDescriptor<TodoItem>()) }
    func projects(_ store: IndexStore) throws -> [ProjectItem] { try store.context.fetch(FetchDescriptor<ProjectItem>()) }

    func arrange(_ store: IndexStore, _ scope: TodoScope, _ options: TodoViewOptions = .init(), lingering: Set<String> = []) throws -> TodoArrangement {
        TodoArrangement(try todos(store), scope: scope, options: options, projects: try projects(store), today: today, lingering: lingering)
    }

    func titles(_ todos: [TodoItem]) -> [String] { todos.map(\.title) }

    func finish(_ t: inout Todo, daysAgo: Int = 0, _ status: TodoStatus = .done) {
        t.setStatus(status)
        t.completed = Date.now.addingTimeInterval(-86_400 * Double(daysAgo))
    }

    // MARK: Columns

    @Test func statusColumns() throws {
        let store = try makeStore()
        try add(store, "b", order: "b") { $0.project = "p" }
        try add(store, "a", order: "a") { $0.project = "p" }
        try add(store, "working") { $0.project = "p"; $0.setStatus(.inProgress) }
        try add(store, "today") { $0.project = "p"; finish(&$0) }
        try add(store, "last week") { $0.project = "p"; finish(&$0, daysAgo: 6) }
        try add(store, "long ago") { $0.project = "p"; finish(&$0, daysAgo: 7) }
        try add(store, "dropped") { $0.project = "p"; finish(&$0, .cancelled) }
        try add(store, "elsewhere")

        let list = try arrange(store, .project("p"))
        let columns = list.columns(by: .status, showsCompleted: true, today: today)
        #expect(columns.map(\.key) == [.status(.todo), .status(.inProgress), .status(.done)])
        #expect(columns.map { titles($0.todos) } == [["a", "b"], ["working"], ["today", "last week"]])
        #expect(titles(columns[2].older) == ["long ago"])
        #expect(columns.map(\.isOrdered) == [true, true, false])
        #expect(list.columns(by: .status, showsCompleted: false, today: today).count == 2)
        // The list's completed section has the cancelled one too.
        #expect(list.completed.count == 4)
    }

    @Test func allTodosByDate() throws {
        let store = try makeStore()
        try add(store, "inbox", order: "b")
        try add(store, "someday", order: "a") { $0.someday = true }
        try add(store, "project", order: "c") { $0.project = "p"; $0.start = PlanDate(today.adding(days: 1)) }
        try add(store, "late") { $0.deadline = PlanDate(today.adding(days: -1)) }
        try add(store, "done") { finish(&$0, daysAgo: 40) }
        try add(store, "deleted") { $0.deleted = .now }
        let parent = try add(store, "parent", order: "d")
        try store.addSubtask(to: parent, title: "subtask")
        let checked = try add(store, "just checked", order: "e") { finish(&$0) }

        let list = try arrange(store, .all, lingering: [checked])
        #expect(Set(titles(list.open)) == ["inbox", "someday", "project", "late", "parent", "just checked"])
        #expect(titles(list.completed) == ["done"])
        let groups = list.groups(by: .date, projects: [], today: today)
        #expect(groups.map(\.key) == [.range(.overdue), .range(.tomorrow), .range(.none)])
        #expect(titles(groups[2].todos) == ["someday", "inbox", "parent", "just checked"])
    }

    @Test func aCheckedCardStaysInItsColumnForAMoment() throws {
        let store = try makeStore()
        let id = try add(store, "working") { $0.setStatus(.inProgress) }
        try store.update(Todo.self, id: id) { $0.setStatus(.done) }
        let list = try arrange(store, .smart(.inbox), lingering: [id])
        #expect(titles(list.open) == ["working"] && list.completed.isEmpty)
        let columns = list.columns(by: .status, showsCompleted: true, today: today, statusBefore: [id: .inProgress])
        #expect(columns.map { $0.todos.count } == [0, 1, 0])
        let after = try arrange(store, .smart(.inbox)).columns(by: .status, showsCompleted: true, today: today)
        #expect(after.map { $0.todos.count } == [0, 0, 1])
    }

    @Test func completedTodosBelongToTheListTheyWereIn() throws {
        let store = try makeStore()
        try add(store, "today") { $0.start = PlanDate(self.today); finish(&$0) }
        try add(store, "inbox") { finish(&$0) }
        try add(store, "inbox, last week") { finish(&$0, daysAgo: 5) }
        try add(store, "inbox, last month") { finish(&$0, daysAgo: 30) }
        try add(store, "today, yesterday") { $0.start = PlanDate(self.today); finish(&$0, daysAgo: 1) }
        #expect(titles(try arrange(store, .smart(.today)).completed) == ["today"])
        #expect(titles(try arrange(store, .smart(.inbox)).completed) == ["inbox", "inbox, last week"])
    }

    @Test func priorityAndProjectColumns() throws {
        let store = try makeStore()
        for (name, order) in [("Two", "b"), ("One", "a"), ("Empty", "c"), ("Other", "d")] {
            var p = Project(title: name)
            p.id = name
            p.order = order
            if name != "Other" { p.area = "home" }
            try store.save(p)
        }
        try add(store, "x") { $0.project = "Two"; $0.priority = .high }
        try add(store, "y") { $0.project = "One" }
        try add(store, "z") { $0.project = "Other" }
        try add(store, "loose") { $0.priority = .low }
        try add(store, "gone") { $0.project = "deleted-project" }

        let area = try arrange(store, .area("home"))
        #expect(Set(titles(area.open)) == ["x", "y"])
        let live = try projects(store)
        let columns = area.columns(by: .project, showsCompleted: false, projects: live, alwaysShown: ["One", "Two", "Empty"], today: today)
        #expect(columns.map(\.key) == [.project("One"), .project("Two"), .project("Empty")])

        let all = try arrange(store, .filter(SavedFilter(name: "All")))
        let byProject = all.columns(by: .project, showsCompleted: false, projects: live, today: today)
        #expect(byProject.map(\.key) == [.project(nil), .project("One"), .project("Two"), .project("Other")])
        #expect(Set(titles(byProject[0].todos)) == ["loose", "gone"])

        let byPriority = all.columns(by: .priority, showsCompleted: false, today: today)
        #expect(byPriority.map(\.key) == Priority.allCases.reversed().map { .priority($0) })
        #expect(byPriority.reduce(0) { $0 + $1.todos.count } == 5)
    }

    // MARK: Order and quick filters

    @Test func sortingAndTurningAround() throws {
        let store = try makeStore()
        try add(store, "no date", order: "a")
        try add(store, "later", order: "b") { $0.start = PlanDate(self.today.adding(days: 5)); $0.priority = .high }
        try add(store, "sooner", order: "c") { $0.deadline = PlanDate(self.today.adding(days: 1)) }
        func sorted(_ sort: FilterSort?, reversed: Bool = false) throws -> [String] {
            var o = TodoViewOptions()
            o.sort = sort
            o.reversed = reversed
            return titles(try arrange(store, .filter(SavedFilter(name: "All", sort: .manual)), o).open)
        }
        #expect(try sorted(nil) == ["no date", "later", "sooner"])
        #expect(try sorted(.date) == ["sooner", "later", "no date"])
        // Turned around, the ones without a date still come last.
        #expect(try sorted(.date, reversed: true) == ["later", "sooner", "no date"])
        #expect(try sorted(.title) == ["later", "no date", "sooner"])
        #expect(try sorted(.title, reversed: true) == ["sooner", "no date", "later"])
        // Ties keep the manual order both ways.
        #expect(try sorted(.priority) == ["later", "no date", "sooner"])
        #expect(try sorted(.priority, reversed: true) == ["no date", "sooner", "later"])
    }

    @Test func quickFiltersNarrowTheList() throws {
        let store = try makeStore()
        try add(store, "a") { $0.tags = ["Home"]; $0.priority = .high }
        try add(store, "b") { $0.tags = ["home"] }
        try add(store, "c") { $0.tags = ["work"]; $0.priority = .high }
        try add(store, "d") { $0.tags = ["home"]; $0.priority = .high; finish(&$0) }
        var o = TodoViewOptions()
        o.tags = ["home"]
        o.priorities = [.high]
        let list = try arrange(store, .smart(.inbox), o)
        #expect(titles(list.open) == ["a"])
        #expect(titles(list.completed) == ["d"])
    }

    @Test func listGroups() throws {
        let store = try makeStore()
        try add(store, "late", order: "a") { $0.deadline = PlanDate(self.today.adding(days: -1)) }
        try add(store, "now", order: "b") { $0.start = PlanDate(self.today); $0.setStatus(.inProgress) }
        try add(store, "whenever", order: "c")
        let list = try arrange(store, .filter(SavedFilter(name: "All", sort: .manual)))
        #expect(list.groups(by: .none, projects: [], today: today).map(\.key) == [.all])
        #expect(list.groups(by: .date, projects: [], today: today).map(\.key) == [.range(.overdue), .range(.today), .range(.none)])
        let status = list.groups(by: .status, projects: [], today: today)
        #expect(status.map(\.key) == [.status(.inProgress), .status(.todo)])
        #expect(titles(status[1].todos) == ["late", "whenever"])
    }

    // MARK: Moving

    @Test func droppingACardWritesOneFile() throws {
        let store = try makeStore()
        let a = try add(store, "a", order: "a"), b = try add(store, "b", order: "b"), c = try add(store, "c", order: "c")
        let moved = try add(store, "moved", order: "z")
        let before = Dictionary(uniqueKeysWithValues: try [a, b, c, moved].map { ($0, try store.record(Todo.self, id: $0)!) })

        try store.place(moved, at: 1, among: [a, b, c], now: .now + 60) { $0.setStatus(.inProgress) }
        let list = try arrange(store, .smart(.inbox))
        #expect(titles(list.open) == ["a", "moved", "b", "c"])
        let after = try #require(try store.record(Todo.self, id: moved))
        #expect(after.status == .inProgress)
        for id in [a, b, c] { #expect(try store.record(Todo.self, id: id) == before[id]) }

        try store.place(moved, at: 99, among: [a, b, c, moved])
        #expect(titles(try arrange(store, .smart(.inbox)).open) == ["a", "b", "c", "moved"])
        try store.place(moved, at: 0, among: [a, b, c])
        #expect(titles(try arrange(store, .smart(.inbox)).open) == ["moved", "a", "b", "c"])
        // Without a place it only changes.
        let order = try store.record(Todo.self, id: moved)?.order
        try store.place(moved, at: nil, among: [a, b, c]) { $0.priority = .high }
        #expect(try store.record(Todo.self, id: moved)?.order == order)
        // Into an empty column.
        try store.place(moved, at: 0, among: []) { $0.setStatus(.todo) }
        #expect(try store.record(Todo.self, id: moved)?.status == .todo)
    }

    @Test func cardsWithTheSameOrderCanStillBeRearranged() throws {
        let store = try makeStore()
        let ids = try ["a", "b", "c"].map { try add(store, $0, order: "V") }.sorted()
        let moved = ids[2]
        try store.place(moved, at: 1, among: [ids[0], ids[1]])
        #expect(try arrange(store, .smart(.inbox)).open.map(\.recordID) == [ids[0], moved, ids[1]])
    }

    @Test func droppingARepeatingTodoOnDoneMakesTheNextOne() throws {
        let store = try makeStore()
        let id = try add(store, "Water") { $0.start = PlanDate(self.today); $0.setRepeat(Recurrence(.day)) }
        try store.place(id, at: nil, among: []) { TodoGroupKey.status(.done).apply(to: &$0) }
        #expect(try store.nextOccurrence(after: id)?.start?.day == today.adding(days: 1))
        try store.place(id, at: 0, among: []) { TodoGroupKey.status(.inProgress).apply(to: &$0) }
        #expect(try store.nextOccurrence(after: id) == nil)
        #expect(try store.record(Todo.self, id: id)?.status == .inProgress)
    }

    // MARK: Calendar

    @Test func daysOfTheCalendar() throws {
        let store = try makeStore()
        let day = today.adding(days: 2)
        try add(store, "plan", order: "b") { $0.start = PlanDate(day); $0.deadline = PlanDate(day.adding(days: 1)) }
        try add(store, "both", order: "a") { $0.start = PlanDate(day); $0.deadline = PlanDate(day) }
        try add(store, "timed", order: "0") { $0.start = PlanDate(day, time: LocalTime(hour: 9, minute: 0)) }
        try add(store, "outside") { $0.start = PlanDate(day.adding(days: 50)) }
        try add(store, "undated")
        try add(store, "someday") { $0.someday = true }
        let list = try arrange(store, .filter(SavedFilter(name: "All", sort: .manual)))
        let calendar = TodoCalendar(open: list.open, in: today...today.adding(days: 30), today: today)
        #expect(calendar[day].map(\.todo.title) == ["both", "plan", "timed"])
        #expect(calendar[day].map(\.isDue) == [true, false, false])
        #expect(calendar[day.adding(days: 1)].map(\.kind) == [.deadline])
        #expect(calendar[today].isEmpty)
        #expect(titles(calendar.undated) == ["undated"])
        let all = calendar.days.values.flatMap { $0 }
        #expect(Set(all.map(\.id)).count == all.count)
    }

    @Test func repeatingTodosShowTheirNextDays() throws {
        let store = try makeStore()
        let monday = LocalDate(year: 2026, month: 12, day: 7)
        try add(store, "weekly") {
            $0.start = PlanDate(monday, time: LocalTime(hour: 8, minute: 0))
            $0.setRepeat(Recurrence(.week, interval: 2, on: [.mon]))
        }
        try add(store, "after") { $0.start = PlanDate(monday); $0.setRepeat(Recurrence(.day, afterCompletion: true)) }
        let items = try todos(store)
        let rules = Dictionary(uniqueKeysWithValues: try items.compactMap { t in
            try store.record(Todo.self, id: t.recordID)?.repeats.map { (t.recordID, $0) }
        })
        func marks(_ from: LocalDate, _ to: LocalDate, today: LocalDate) -> [LocalDate] {
            TodoCalendar(open: items, rules: rules, in: from...to, today: today).days.values.flatMap { $0 }
                .filter { $0.kind == .repeated }.map(\.day).sorted()
        }
        let december = LocalDate(year: 2026, month: 12, day: 1)...LocalDate(year: 2026, month: 12, day: 31)
        #expect(marks(december.lowerBound, december.upperBound, today: monday) == [LocalDate(year: 2026, month: 12, day: 21)])
        // An overdue one goes on from today, not from the past.
        #expect(marks(december.lowerBound, december.upperBound, today: LocalDate(year: 2026, month: 12, day: 22)).isEmpty)
        // A range far ahead starts there and keeps the rhythm.
        let far = marks(LocalDate(year: 2027, month: 6, day: 1), LocalDate(year: 2027, month: 6, day: 30), today: monday)
        #expect(far == [LocalDate(year: 2027, month: 6, day: 7), LocalDate(year: 2027, month: 6, day: 21)])
    }

    @Test func upcomingCalendarHasEverythingWithADate() throws {
        let store = try makeStore()
        try add(store, "today") { $0.start = PlanDate(self.today) }
        try add(store, "next") { $0.start = PlanDate(self.today.adding(days: 1)) }
        #expect(titles(try arrange(store, .smart(.upcoming)).open) == ["next"])
        #expect(try arrange(store, .smart(.upcoming), TodoViewOptions(layout: .calendar)).open.count == 2)
    }
}
