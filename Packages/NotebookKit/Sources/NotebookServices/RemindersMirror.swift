import EventKit
import Foundation
import NotebookCore

/// Mirrors todos that have reminders into a list in Apple Reminders (PLAN.md 9.2), so alerts fire on
/// every device through Apple's own sync. The decisions are `ReminderMirrorPlanner`'s; this class reads
/// and writes Reminders with EventKit and remembers, per device, which reminder belongs to which todo.
@MainActor
public final class RemindersMirror {
    public enum Access: Equatable, Sendable {
        case notDetermined, granted, denied
    }

    /// The list's name in Reminders ("Tod", or "Tod Dev" for the debug build).
    public let listName: String
    /// The list's name before the app was renamed: a list made under it is adopted and retitled.
    private let formerListName: String?
    /// The deep-link scheme used as the marker in each reminder's notes.
    public let scheme: String
    /// Called when the todo should be completed (`true`) or reopened because that happened in Reminders.
    public var setTodoDone: (@MainActor (_ todoID: String, _ done: Bool) -> Void)?
    /// Called when Reminders changed (on this device or through iCloud); the app runs a pass soon after.
    public var onStoreChanged: (@MainActor () -> Void)?

    private let store = EKEventStore()
    private let stateURL: URL
    private let defaults: UserDefaults
    private var calendarKey: String { Self.calendarKey(listName) }
    private static func calendarKey(_ name: String) -> String { "remindersMirror.calendar.\(name)" }
    private var observer: (any NSObjectProtocol)?

    public init(listName: String, formerListName: String? = nil, scheme: String, stateURL: URL, defaults: UserDefaults = .standard) {
        self.listName = listName
        self.formerListName = formerListName
        self.scheme = scheme
        self.stateURL = stateURL
        self.defaults = defaults
        if let formerListName { Self.moveSavedList(from: formerListName, to: listName, in: defaults) }
    }

    /// Carries the saved list over to the new name, so the same list (and what is recorded about it) stays in use.
    static func moveSavedList(from old: String, to new: String, in defaults: UserDefaults) {
        for suffix in ["", ".seen"] {
            let oldKey = calendarKey(old) + suffix, newKey = calendarKey(new) + suffix
            guard let id = defaults.string(forKey: oldKey) else { continue }
            if defaults.string(forKey: newKey) == nil { defaults.set(id, forKey: newKey) }
            defaults.removeObject(forKey: oldKey)
        }
    }

    public var access: Access {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: .notDetermined
        case .fullAccess: .granted
        default: .denied
        }
    }

    /// Asks for full access to Reminders (needed to read the list back). Returns whether it was granted.
    public func requestAccess() async -> Bool {
        if access == .granted { return true }
        let granted = (try? await store.requestFullAccessToReminders()) ?? false
        if granted { store.reset() }
        return granted
    }

    /// Starts listening for changes in Reminders.
    public func startObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onStoreChanged?() }
        }
    }

    public func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    public struct PassResult: Sendable, Equatable {
        public var created = 0, updated = 0, removed = 0, todosChanged = 0
        public init() {}
    }

    /// One mirror pass over `todos` (live todos with reminders, open or not).
    @discardableResult
    public func run(todos: [MirrorTodo]) async throws -> PassResult {
        guard access == .granted else { return PassResult() }
        let calendar = try mirrorCalendar()
        var state = loadState()
        if defaults.string(forKey: calendarKey + ".seen") != calendar.calendarIdentifier {
            // A new (or recreated) list: nothing recorded applies to it.
            state = [:]
            defaults.set(calendar.calendarIdentifier, forKey: calendarKey + ".seen")
        }

        let found = await fetchReminders(in: calendar)
        let actions = ReminderMirrorPlanner.plan(todos: todos, reminders: found, state: state)
        var result = PassResult()
        var dirty = false
        for action in actions {
            switch action {
            case .create(let t):
                let r = EKReminder(eventStore: store)
                r.calendar = calendar
                apply(t, to: r)
                try store.save(r, commit: false)
                dirty = true
                state[t.id] = MirrorEntry(reminderID: r.calendarItemIdentifier, fingerprint: t.fingerprint, completed: !t.isOpen)
                result.created += 1
            case .update(let id, let t):
                guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { continue }
                apply(t, to: r)
                try store.save(r, commit: false)
                dirty = true
                state[t.id] = MirrorEntry(reminderID: id, fingerprint: t.fingerprint, completed: !t.isOpen)
                result.updated += 1
            case .remove(let id, let todoID):
                if let r = store.calendarItem(withIdentifier: id) as? EKReminder {
                    try store.remove(r, commit: false)
                    dirty = true
                    result.removed += 1
                }
                if state[todoID]?.reminderID == id { state[todoID] = nil }
            case .setTodoDone(let todoID, let done):
                setTodoDone?(todoID, done)
                result.todosChanged += 1
            case .record(let todoID, let entry):
                state[todoID] = entry
            }
        }
        if dirty { try store.commit() }
        saveState(state)
        return result
    }

    /// Deletes the mirror list and forgets the state (turning the feature off on this device).
    public func removeList() throws {
        if let id = defaults.string(forKey: calendarKey), let cal = store.calendar(withIdentifier: id) {
            try store.removeCalendar(cal, commit: true)
        }
        defaults.removeObject(forKey: calendarKey)
        defaults.removeObject(forKey: calendarKey + ".seen")
        saveState([:])
    }

    // MARK: - EventKit

    /// The mirror list, found by its saved identifier or its name, created if missing.
    private func mirrorCalendar() throws -> EKCalendar {
        if let id = defaults.string(forKey: calendarKey), let cal = store.calendar(withIdentifier: id) {
            retitleIfFormer(cal)
            return cal
        }
        // Another device may already have made the list (it syncs through iCloud): adopt it by name.
        let lists = store.calendars(for: .reminder).filter(\.allowsContentModifications)
        if let cal = lists.first(where: { $0.title == listName }) ?? lists.first(where: { $0.title == formerListName }) {
            defaults.set(cal.calendarIdentifier, forKey: calendarKey)
            retitleIfFormer(cal)
            return cal
        }
        let cal = EKCalendar(for: .reminder, eventStore: store)
        cal.title = listName
        guard let source = store.defaultCalendarForNewReminders()?.source
                ?? store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .local }) else {
            throw MirrorError.noReminderAccount
        }
        cal.source = source
        try store.saveCalendar(cal, commit: true)
        defaults.set(cal.calendarIdentifier, forKey: calendarKey)
        return cal
    }

    /// Gives a list from before the rename its new title. A title the user chose is left alone, and a
    /// failure is harmless: the list is found by its identifier.
    private func retitleIfFormer(_ calendar: EKCalendar) {
        guard let formerListName, calendar.title == formerListName else { return }
        calendar.title = listName
        try? store.saveCalendar(calendar, commit: true)
    }

    private func fetchReminders(in calendar: EKCalendar) async -> [MirroredReminder] {
        let predicate = store.predicateForReminders(in: [calendar])
        return await withCheckedContinuation { continuation in
            Self.fetch(predicate, from: store, scheme: scheme) { continuation.resume(returning: $0) }
        }
    }

    /// Nonisolated on purpose: EventKit calls the completion on a background queue, and a closure
    /// written in this main-actor class would be main-actor isolated and trap when it runs there.
    nonisolated private static func fetch(
        _ predicate: NSPredicate, from store: EKEventStore, scheme: String,
        completion: @escaping @Sendable ([MirroredReminder]) -> Void
    ) {
        store.fetchReminders(matching: predicate) { reminders in
            completion((reminders ?? []).compactMap { r in
                guard let id = ReminderMirrorPlanner.todoID(inNotes: r.notes, scheme: scheme) else { return nil }
                return MirroredReminder(reminderID: r.calendarItemIdentifier, todoID: id, isCompleted: r.isCompleted)
            })
        }
    }

    private func apply(_ t: MirrorTodo, to r: EKReminder) {
        r.title = t.title.isEmpty ? String(localized: "Untitled") : t.title
        r.notes = ReminderMirrorPlanner.notes(for: t, scheme: scheme)
        r.url = URL(string: ReminderMirrorPlanner.marker(todoID: t.id, scheme: scheme))
        if let due = t.due {
            var c = DateComponents(year: due.day.year, month: due.day.month, day: due.day.day)
            if let time = due.time {
                c.hour = time.hour
                c.minute = time.minute
            }
            r.dueDateComponents = c
        } else {
            r.dueDateComponents = nil
        }
        for alarm in r.alarms ?? [] { r.removeAlarm(alarm) }
        for date in t.alarms { r.addAlarm(EKAlarm(absoluteDate: date)) }
        if r.isCompleted != !t.isOpen { r.isCompleted = !t.isOpen }
    }

    public enum MirrorError: LocalizedError {
        case noReminderAccount
        public var errorDescription: String? {
            String(localized: "There is no account to keep reminders in. Open Reminders once and try again.")
        }
    }

    // MARK: - State

    private func loadState() -> [String: MirrorEntry] {
        guard let data = try? Data(contentsOf: stateURL) else { return [:] }
        return (try? JSONDecoder().decode([String: MirrorEntry].self, from: data)) ?? [:]
    }

    private func saveState(_ state: [String: MirrorEntry]) {
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }
}
