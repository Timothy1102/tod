import Foundation

// Mirroring todos that have reminders into a list in Apple Reminders (PLAN.md 9.2), so Apple's own
// sync delivers the alerts on every device whether or not Tod has run there.
//
// This file is the decision logic only: given the todos, the reminders found in the list, and what
// the last pass recorded, it says what to change on either side. `TodServices.RemindersMirror`
// carries it out with EventKit.
//
// Rules:
// - Tod owns the reminder's title, notes, due date and alarms: they follow the todo, and edits to
//   them in Reminders are overwritten the next time the todo changes (not before, so a snooze set in
//   Reminders lasts until then).
// - Completion goes both ways: completing (or reopening) on either side does the same on the other.
//   If both changed since the last pass, the reminder's side wins (it is the newer action in practice:
//   the pass runs right after every edit in Tod).
// - A reminder deleted in Reminders is not recreated unless the todo changes afterwards.
// - A todo that is deleted, or loses all its reminders, has its reminder removed.

/// The parts of a todo that the mirrored reminder shows.
public struct MirrorTodo: Sendable, Hashable {
    public var id: String
    public var title: String
    public var notes: String
    public var isOpen: Bool
    /// Deadline if there is one, else start.
    public var due: PlanDate?
    /// When each reminder fires (absolute alarms).
    public var alarms: [Date]

    public init(id: String, title: String, notes: String = "", isOpen: Bool = true, due: PlanDate? = nil, alarms: [Date] = []) {
        self.id = id
        self.title = title
        self.notes = notes
        self.isOpen = isOpen
        self.due = due
        self.alarms = alarms
    }

    /// Changes whenever anything the reminder shows changes.
    public var fingerprint: String {
        let alarmText = alarms.map { String(Int($0.timeIntervalSince1970)) }.joined(separator: ",")
        let text = [title, notes, isOpen ? "open" : "closed", due?.description ?? "-", alarmText].joined(separator: "\u{1F}")
        return StableHash.hex(text)
    }
}

extension Todo {
    /// What its mirrored reminder shows.
    public func mirrored(calendar: Calendar = .current, defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) -> MirrorTodo {
        let alarms = Array(Set(reminderDates(calendar: calendar, defaultTime: defaultTime).compactMap { $0 })).sorted()
        let firstLines = notes.text.split(separator: "\n", omittingEmptySubsequences: false).prefix(20).joined(separator: "\n")
        return MirrorTodo(id: id, title: title, notes: firstLines.trimmingCharacters(in: .whitespacesAndNewlines),
                          isOpen: status.isOpen, due: deadline ?? start, alarms: alarms)
    }
}

/// A reminder found in the mirror list that carries a todo marker.
public struct MirroredReminder: Sendable, Hashable {
    public var reminderID: String
    public var todoID: String
    public var isCompleted: Bool

    public init(reminderID: String, todoID: String, isCompleted: Bool) {
        self.reminderID = reminderID
        self.todoID = todoID
        self.isCompleted = isCompleted
    }
}

/// What the last pass recorded for one todo (kept on the device, not synced).
public struct MirrorEntry: Codable, Sendable, Hashable {
    public var reminderID: String
    /// `MirrorTodo.fingerprint` last written to the reminder.
    public var fingerprint: String
    /// The reminder's completion as last seen.
    public var completed: Bool

    public init(reminderID: String, fingerprint: String, completed: Bool) {
        self.reminderID = reminderID
        self.fingerprint = fingerprint
        self.completed = completed
    }
}

public enum MirrorAction: Sendable, Hashable {
    /// Create a reminder for the todo.
    case create(MirrorTodo)
    /// Rewrite the reminder from the todo (title, notes, due, alarms, completion).
    case update(reminderID: String, MirrorTodo)
    /// Delete the reminder.
    case remove(reminderID: String, todoID: String)
    /// Completed (`true`) or reopened in Reminders: do the same to the todo.
    case setTodoDone(todoID: String, done: Bool)
    /// Nothing to change, but the state for this todo is now this (e.g. after seeing a reminder completed
    /// that already matches the todo, or adopting another device's reminder).
    case record(todoID: String, MirrorEntry?)
}

public enum ReminderMirrorPlanner {
    /// - Parameters:
    ///   - todos: live todos that have reminders, open or not.
    ///   - reminders: reminders in the mirror list that carry a todo marker.
    ///   - state: what the last pass recorded, by todo ID.
    public static func plan(todos: [MirrorTodo], reminders: [MirroredReminder], state: [String: MirrorEntry]) -> [MirrorAction] {
        var actions: [MirrorAction] = []
        let todoByID = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // One reminder per todo: if two devices both created one, keep the one this device knows, else the first.
        var reminderByTodo: [String: MirroredReminder] = [:]
        for r in reminders.sorted(by: { $0.reminderID < $1.reminderID }) {
            if let kept = reminderByTodo[r.todoID] {
                let keepNew = state[r.todoID]?.reminderID == r.reminderID
                actions.append(.remove(reminderID: keepNew ? kept.reminderID : r.reminderID, todoID: r.todoID))
                if keepNew { reminderByTodo[r.todoID] = r }
            } else {
                reminderByTodo[r.todoID] = r
            }
        }

        let ids = Set(todoByID.keys).union(reminderByTodo.keys).union(state.keys).sorted()
        for id in ids {
            let todo = todoByID[id], reminder = reminderByTodo[id], entry = state[id]
            switch (todo, reminder) {
            case (nil, let r?):
                // Deleted, or no reminders any more.
                actions.append(.remove(reminderID: r.reminderID, todoID: id))
                actions.append(.record(todoID: id, nil))
            case (nil, nil):
                actions.append(.record(todoID: id, nil))
            case (let t?, nil):
                if let entry {
                    // Deleted in Reminders: recreate only if the todo changed since (and is still open).
                    if t.isOpen && t.fingerprint != entry.fingerprint { actions.append(.create(t)) }
                } else if t.isOpen {
                    actions.append(.create(t))
                }
            case (let t?, let r?):
                guard let entry, entry.reminderID == r.reminderID else {
                    // Made by another device, or this device's state was lost: the todo is the truth.
                    actions.append(.update(reminderID: r.reminderID, t))
                    continue
                }
                if r.isCompleted != entry.completed {
                    // Completed or reopened in Reminders.
                    if r.isCompleted == t.isOpen {
                        actions.append(.setTodoDone(todoID: id, done: r.isCompleted))
                    }
                    var seen = entry
                    seen.completed = r.isCompleted
                    // The todo's new state is written back next pass only if something else changed too.
                    var expected = t
                    expected.isOpen = !r.isCompleted
                    seen.fingerprint = t.fingerprint == entry.fingerprint ? expected.fingerprint : entry.fingerprint
                    actions.append(.record(todoID: id, seen))
                } else if t.fingerprint != entry.fingerprint {
                    actions.append(.update(reminderID: r.reminderID, t))
                }
            }
        }
        return actions
    }

    /// The marker put in a mirrored reminder's notes, which ties it to its todo: the todo's deep link.
    public static func marker(todoID: String, scheme: String) -> String {
        "\(scheme)://todo/\(todoID)"
    }

    /// The todo ID in a reminder's notes, if it carries a marker of this scheme, or of the one it replaced.
    /// The marker is the last line, so of several links the last one counts.
    public static func todoID(inNotes notes: String?, scheme: String) -> String? {
        let schemes = [scheme, FormerName.schemes[scheme]].compactMap { $0 }
        guard let notes, let range = schemes.compactMap({ notes.range(of: "\($0)://todo/", options: .backwards) })
            .max(by: { $0.upperBound < $1.upperBound }) else { return nil }
        let id = notes[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return id.isEmpty ? nil : String(id)
    }

    /// The reminder's notes: the todo's notes, then the marker on its own line.
    public static func notes(for todo: MirrorTodo, scheme: String) -> String {
        let marker = marker(todoID: todo.id, scheme: scheme)
        return todo.notes.isEmpty ? marker : todo.notes + "\n\n" + marker
    }
}

/// A small stable hash (FNV-1a, 64-bit) for fingerprints; `hashValue` changes between launches.
public enum StableHash {
    public static func hex(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in text.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }
}
