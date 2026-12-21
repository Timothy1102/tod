import Foundation
import Testing
@testable import NotebookCore

@Suite("Apple Reminders mirror planning")
struct ReminderMirrorTests {
    let alarm = Date(timeIntervalSince1970: 1_800_000_000)

    func todo(_ id: String, _ title: String = "Call", open: Bool = true) -> MirrorTodo {
        MirrorTodo(id: id, title: title, isOpen: open, due: PlanDate("2026-12-24"), alarms: [alarm])
    }

    func entry(_ t: MirrorTodo, reminder: String = "R1", completed: Bool? = nil) -> MirrorEntry {
        MirrorEntry(reminderID: reminder, fingerprint: t.fingerprint, completed: completed ?? !t.isOpen)
    }

    @Test func createsRemindersForOpenTodosOnly() {
        let actions = ReminderMirrorPlanner.plan(todos: [todo("A"), todo("B", open: false)], reminders: [], state: [:])
        #expect(actions == [.create(todo("A"))])
    }

    @Test func leavesAnUnchangedPairAlone() {
        let t = todo("A")
        let actions = ReminderMirrorPlanner.plan(todos: [t], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: false)], state: ["A": entry(t)])
        #expect(actions.isEmpty)
    }

    @Test func pushesTodoEdits() {
        let old = todo("A"), new = todo("A", "Call the bank")
        let actions = ReminderMirrorPlanner.plan(todos: [new], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: false)], state: ["A": entry(old)])
        #expect(actions == [.update(reminderID: "R1", new)])
    }

    @Test func completingTheTodoCompletesTheReminder() {
        let old = todo("A"), done = todo("A", open: false)
        let actions = ReminderMirrorPlanner.plan(todos: [done], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: false)], state: ["A": entry(old)])
        #expect(actions == [.update(reminderID: "R1", done)])
    }

    @Test func completingInRemindersCompletesTheTodoAndSettles() {
        let t = todo("A")
        let actions = ReminderMirrorPlanner.plan(todos: [t], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: true)], state: ["A": entry(t)])
        let expected = MirrorEntry(reminderID: "R1", fingerprint: todo("A", open: false).fingerprint, completed: true)
        #expect(actions == [.setTodoDone(todoID: "A", done: true), .record(todoID: "A", expected)])

        // Next pass: the todo is now done; nothing more to do.
        let next = ReminderMirrorPlanner.plan(todos: [todo("A", open: false)], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: true)], state: ["A": expected])
        #expect(next.isEmpty)
    }

    @Test func reopeningInRemindersReopensTheTodo() {
        let done = todo("A", open: false)
        let actions = ReminderMirrorPlanner.plan(todos: [done], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: false)], state: ["A": entry(done)])
        #expect(actions.first == .setTodoDone(todoID: "A", done: false))
    }

    @Test func bothSidesChangedKeepsTheTodoEditAndTheReminderCompletion() {
        let old = todo("A"), renamed = todo("A", "Renamed")
        let actions = ReminderMirrorPlanner.plan(todos: [renamed], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: true)], state: ["A": entry(old)])
        guard case .record(_, let seen?) = actions.last else { Issue.record("no record"); return }
        #expect(actions.first == .setTodoDone(todoID: "A", done: true))
        // The rename is still pending, so the next pass (todo now done) rewrites the reminder.
        var doneRenamed = renamed
        doneRenamed.isOpen = false
        let next = ReminderMirrorPlanner.plan(todos: [doneRenamed], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: true)], state: ["A": seen])
        #expect(next == [.update(reminderID: "R1", doneRenamed)])
    }

    @Test func removesRemindersOfDeletedTodos() {
        let t = todo("A")
        let actions = ReminderMirrorPlanner.plan(todos: [], reminders: [.init(reminderID: "R1", todoID: "A", isCompleted: false)], state: ["A": entry(t)])
        #expect(actions == [.remove(reminderID: "R1", todoID: "A"), .record(todoID: "A", nil)])
    }

    @Test func doesNotRecreateAReminderDeletedInRemindersUntilTheTodoChanges() {
        let t = todo("A")
        #expect(ReminderMirrorPlanner.plan(todos: [t], reminders: [], state: ["A": entry(t)]).isEmpty)
        let edited = todo("A", "Edited")
        #expect(ReminderMirrorPlanner.plan(todos: [edited], reminders: [], state: ["A": entry(t)]) == [.create(edited)])
    }

    @Test func adoptsAnotherDevicesReminderAndRemovesDuplicates() {
        let t = todo("A")
        let actions = ReminderMirrorPlanner.plan(todos: [t], reminders: [
            .init(reminderID: "R2", todoID: "A", isCompleted: false),
            .init(reminderID: "R1", todoID: "A", isCompleted: false),
        ], state: [:])
        #expect(actions == [.remove(reminderID: "R2", todoID: "A"), .update(reminderID: "R1", t)])
    }

    @Test func keepsTheDuplicateThisDeviceKnows() {
        let t = todo("A")
        let actions = ReminderMirrorPlanner.plan(todos: [t], reminders: [
            .init(reminderID: "R1", todoID: "A", isCompleted: false),
            .init(reminderID: "R2", todoID: "A", isCompleted: false),
        ], state: ["A": entry(t, reminder: "R2")])
        #expect(actions == [.remove(reminderID: "R1", todoID: "A")])
    }

    @Test func markerRoundTrip() {
        let t = MirrorTodo(id: "7C0E-AB", title: "x", notes: "Ask about the limit.\nnotebook://todo/OTHER in text")
        let notes = ReminderMirrorPlanner.notes(for: t, scheme: "notebook")
        #expect(ReminderMirrorPlanner.todoID(inNotes: notes, scheme: "notebook") == "7C0E-AB")
        #expect(ReminderMirrorPlanner.todoID(inNotes: notes, scheme: "notebook-dev") == nil)
        #expect(ReminderMirrorPlanner.todoID(inNotes: "plain reminder", scheme: "notebook") == nil)
    }

    @Test func todoMirrorUsesDeadlineThenStartAndAllFireDates() {
        var t = Todo(title: "Pay rent", start: PlanDate("2026-12-22"), deadline: PlanDate("2026-12-24T17:00"),
                     reminders: [.beforeDeadline("P1D"), .at(PlanDate("2026-12-22T09:00")!)])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let m = t.mirrored(calendar: cal)
        #expect(m.due == PlanDate("2026-12-24T17:00"))
        #expect(m.alarms == [PlanDate("2026-12-22T09:00")!.instant(in: cal), PlanDate("2026-12-23T17:00")!.instant(in: cal)])
        t.deadline = nil
        #expect(t.mirrored(calendar: cal).due == PlanDate("2026-12-22"))
    }
}
