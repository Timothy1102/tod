import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData
import NotebookShared

@MainActor
@Suite("Widget snapshot and integration queries")
struct IntegrationTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "integration-\(UUID().uuidString)", inMemory: true))
    }

    @Test func snapshotHoldsOpenTodosProjectsInboxCountAndPinnedNotes() throws {
        let store = try makeStore()
        let today = LocalDate(year: 2026, month: 12, day: 21)
        let project = Project(title: "Errands")
        try store.save(project)
        var withProject = Todo(title: "Buy stamps", start: PlanDate(today), order: "a2")
        withProject.project = project.id
        let todos = [
            withProject,
            Todo(title: "Pay rent", deadline: PlanDate(today.adding(days: -2), time: LocalTime(hour: 17, minute: 0)), order: "a1"),
            Todo(title: "Next month", start: PlanDate(today.adding(days: 30))),
            Todo(title: "Done", status: .done, start: PlanDate(today)),
            Todo(title: "Inbox 1"), Todo(title: "Inbox 2"),
        ]
        for t in todos { try store.save(t) }
        let sub = try #require(try store.addSubtask(to: withProject.id, title: "Sub"))
        try store.update(Todo.self, id: sub.id) { $0.start = PlanDate(today) }
        try store.save(Note(title: "Pinned", body: "Body text", pinned: true))
        try store.save(Note(title: "Archived pinned", pinned: true, archived: true))
        try store.save(Note(title: "Plain"))

        let snap = try store.widgetSnapshot(hasFolder: true, today: today)
        // Dated first, then the rest; done todos and subtasks are left out.
        #expect(snap.todos.prefix(3).map(\.title) == ["Pay rent", "Buy stamps", "Next month"])
        #expect(Set(snap.todos.dropFirst(3).map(\.title)) == ["Inbox 1", "Inbox 2"])
        #expect(snap.projects?.map(\.title) == ["Errands"])
        #expect(snap.todos[1].projectID == project.id)
        #expect(snap.todos.first?.time != nil)
        #expect(snap.todos[1].project == "Errands")
        #expect(snap.inboxCount == 3) // "Pay rent" has a deadline but no start: still in the Inbox
        #expect(snap.pinnedNotes.map(\.title) == ["Pinned"])
        #expect(snap.today(on: today.description).map(\.title) == ["Pay rent", "Buy stamps"])
    }

    @Test func appendAddsAParagraph() throws {
        let store = try makeStore()
        let note = Note(title: "Log", body: "First line\n")
        try store.save(note)
        #expect(try store.append("  Second  ", toNote: note.id))
        #expect(try store.record(Note.self, id: note.id)?.body == "First line\n\nSecond\n")
        let empty = Note(title: "Empty")
        try store.save(empty)
        try store.append("Hello", toNote: empty.id)
        #expect(try store.record(Note.self, id: empty.id)?.body == "Hello\n")
        #expect(try !store.append("x", toNote: "missing"))
    }

    @Test func mirrorTodosIncludeCompletedOnesWithReminders() throws {
        let store = try makeStore()
        try store.save(Todo(title: "Open", reminders: [.at(PlanDate("2026-12-22T09:00")!)]))
        try store.save(Todo(title: "Done", status: .done, reminders: [.at(PlanDate("2026-12-22T09:00")!)]))
        try store.save(Todo(title: "No reminder"))
        var trashed = Todo(title: "Trashed", reminders: [.at(PlanDate("2026-12-22T09:00")!)])
        trashed.deleted = .now
        try store.save(trashed)
        #expect(Set(try store.todosForReminderMirror().map(\.title)) == ["Open", "Done"])
    }
}
