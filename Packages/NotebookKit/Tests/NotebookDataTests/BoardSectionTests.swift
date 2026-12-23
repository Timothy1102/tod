import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData

@MainActor
@Suite("Board sections")
struct BoardSectionTests {
    let today = LocalDate.today()

    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "sections-\(UUID().uuidString)", inMemory: true))
    }

    @discardableResult
    func add(_ store: IndexStore, _ title: String, order: String = "V", _ change: (inout Todo) -> Void = { _ in }) throws -> String {
        var t = Todo(title: title)
        t.order = order
        change(&t)
        try store.save(t)
        return t.id
    }

    func columns(_ store: IndexStore) throws -> [BoardColumn] {
        let todos = try store.context.fetch(FetchDescriptor<TodoItem>())
        return TodoArrangement(todos, scope: .all, options: .init(), today: today)
            .columns(by: .status, showsCompleted: true, today: today)
    }

    func sectionNames(_ store: IndexStore) throws -> [String] {
        try store.context.fetch(FetchDescriptor<BoardSectionItem>(predicate: #Predicate { $0.deletedAt == nil }))
            .sortedByOrder().map(\.name)
    }

    @Test func eachColumnIsSplitWithOtherLast() throws {
        let store = try makeStore()
        let work = try #require(try store.addSection(named: "Work")).id
        let home = try #require(try store.addSection(named: "Home")).id
        try add(store, "report", order: "b") { $0.section = work }
        try add(store, "slides", order: "a") { $0.section = work; $0.setStatus(.inProgress) }
        try add(store, "loose")
        try add(store, "from a section that is gone") { $0.section = "nowhere" }
        try add(store, "shipped") { $0.section = work; $0.setStatus(.done) }

        let lanes = try columns(store).lanes(in: [work, home])
        #expect(lanes.map(\.id) == [work, home, BoardLane.other])
        #expect(lanes.map(\.count) == [3, 0, 2])
        #expect(lanes[0].columns.map { $0.todos.map(\.title) } == [["report"], ["slides"], ["shipped"]])
        // Every lane has every column, to drop cards on.
        #expect(lanes[1].columns.map(\.key) == [.status(.todo), .status(.inProgress), .status(.done)])
        #expect(Set(lanes[2].columns[0].todos.map(\.title)) == ["loose", "from a section that is gone"])
    }

    @Test func aDeletedSectionKeepsItsTodosForWhenItComesBack() throws {
        let store = try makeStore()
        let work = try #require(try store.addSection(named: "Work")).id
        let todo = try add(store, "report") { $0.section = work }

        try store.trash(BoardSection.self, id: work)
        #expect(try sectionNames(store).isEmpty)
        #expect(try store.record(Todo.self, id: todo)?.section == work)
        #expect(try columns(store).lanes(in: []).map(\.count) == [1])

        try store.restore(BoardSection.self, id: work)
        #expect(try columns(store).lanes(in: [work]).map(\.count) == [1, 0])
    }

    @Test func sectionsAreAddedBelowAndMoved() throws {
        let store = try makeStore()
        let a = try #require(try store.addSection(named: "  A "))
        let b = try #require(try store.addSection(named: "B"))
        let c = try #require(try store.addSection(named: "C"))
        #expect(try store.addSection(named: "   ") == nil)
        #expect(try sectionNames(store) == ["A", "B", "C"])

        try store.moveSection(id: c.id, by: -1)
        #expect(try sectionNames(store) == ["A", "C", "B"])
        try store.moveSection(id: a.id, by: 1)
        #expect(try sectionNames(store) == ["C", "A", "B"])
        // Already at the end.
        try store.moveSection(id: b.id, by: 1)
        try store.moveSection(id: c.id, by: -1)
        #expect(try sectionNames(store) == ["C", "A", "B"])
    }

    @Test func aCardPlacedInASectionIsOrderedAmongItsCards() throws {
        let store = try makeStore()
        let work = try #require(try store.addSection(named: "Work")).id
        try add(store, "first", order: "a") { $0.section = work }
        try add(store, "between, in Other", order: "b")
        let second = try add(store, "second", order: "c") { $0.section = work }
        let moved = try add(store, "moved", order: "d")

        let cell = try columns(store).lanes(in: [work])[0].columns[0]
        try store.place(moved, at: 1, among: cell.todos.map(\.recordID)) { $0.section = work }

        let lanes = try columns(store).lanes(in: [work])
        #expect(lanes[0].columns[0].todos.map(\.title) == ["first", "moved", "second"])
        #expect(lanes[1].columns[0].todos.map(\.title) == ["between, in Other"])
        #expect(try store.record(Todo.self, id: second)?.order == "c")
    }

    @Test func copiesAndRepeatsStayInTheSection() throws {
        let store = try makeStore()
        let work = try #require(try store.addSection(named: "Work")).id
        let todo = try add(store, "weekly") {
            $0.section = work
            $0.start = PlanDate(self.today)
            $0.setRepeat(Recurrence(.week))
        }
        #expect(try store.duplicateTodo(id: todo)?.section == work)
        try store.update(Todo.self, id: todo) { $0.setStatus(.done) }
        #expect(try store.nextOccurrence(after: todo)?.section == work)
    }
}
