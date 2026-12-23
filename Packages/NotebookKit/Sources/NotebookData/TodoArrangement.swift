import Foundation
import NotebookCore

/// Where a list of todos comes from.
public enum TodoScope {
    /// Every todo (the menu bar popup).
    case all
    case smart(SmartList)
    case project(String)
    case area(String)
    case filter(SavedFilter)
}

/// The todos of one list after its quick filters, in its order: what the list, the board and the calendar all show.
public struct TodoArrangement {
    /// Open todos, and ones completed a moment ago that still linger.
    public private(set) var open: [TodoItem] = []
    /// Completed and cancelled todos, newest first. For the built-in lists only recent ones (`recentDays`).
    public private(set) var completed: [TodoItem] = []

    /// How long completed todos stay on a board, today included.
    public static let recentDays = 7

    public init(_ todos: [TodoItem], scope: TodoScope, options: TodoViewOptions, projects: [ProjectItem] = [], today: LocalDate,
                lingering: Set<String> = []) {
        let areas = Dictionary(projects.compactMap { p in p.areaID.map { (p.recordID, $0) } }, uniquingKeysWith: { a, _ in a })
        let isOpen = { (t: TodoItem) in t.isOpen || lingering.contains(t.recordID) }
        var usual = FilterSort.manual

        switch scope {
        case .all:
            let mine = todos.filter { $0.deletedAt == nil && $0.parentID == nil }
            open = mine.filter(isOpen).sortedByOrder()
            completed = mine.filter { !isOpen($0) }
        case .smart(.upcoming) where options.layout == .calendar:
            // The calendar over everything: today and overdue todos belong on it too.
            open = todos.filter { $0.deletedAt == nil && $0.parentID == nil && isOpen($0) }.sortedByOrder()
            completed = todos.filter { $0.deletedAt == nil && $0.parentID == nil && !isOpen($0) }
        case .smart(let list):
            open = list.filter(todos, today: today, lingering: lingering)
            if list != .logbook {
                // A completed todo belongs to the list it would be in if it were still open.
                let since = list == .today ? today : today.adding(days: 1 - Self.recentDays)
                completed = todos.filter { t in
                    !isOpen(t) && t.completedDay.map { $0 >= since } == true && list.includes(t, today: today, lingering: [t.recordID])
                }
            }
        case .project(let id):
            let mine = todos.filter { $0.projectID == id && $0.deletedAt == nil && $0.parentID == nil }
            open = mine.filter(isOpen).sortedByOrder()
            completed = mine.filter { !isOpen($0) }
        case .area(let id):
            let mine = todos.filter { $0.deletedAt == nil && $0.parentID == nil && $0.projectID.flatMap { areas[$0] } == id }
            open = mine.filter(isOpen).sortedByOrder()
            completed = mine.filter { !isOpen($0) }
        case .filter(let saved):
            var all = saved
            all.filter.includesCompleted = true
            all.sort = .manual
            usual = saved.sort
            let mine = all.apply(to: todos, projects: projects, today: today, lingering: lingering)
            open = mine.filter(isOpen)
            completed = mine.filter { !isOpen($0) }
        }

        if options.isFiltering {
            let filter = options.filter
            let fits = { (t: TodoItem) in filter.matches(t, areaOfProject: areas, today: today, lingering: lingering) }
            open = open.filter(fits)
            completed = completed.filter(fits)
        }
        open = open.sorted(by: options.sort ?? usual, reversed: options.reversed)
        completed.sort { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
    }

    // MARK: Groups of a list

    /// The open todos in sections, without empty ones.
    public func groups(by grouping: TodoViewOptions.Grouping, projects: [ProjectItem], today: LocalDate,
                       statusBefore: [String: TodoStatus] = [:]) -> [(key: TodoGroupKey, todos: [TodoItem])] {
        let keys: [TodoGroupKey]
        let key: (TodoItem) -> TodoGroupKey
        switch grouping {
        case .none:
            return open.isEmpty ? [] : [(.all, open)]
        case .status:
            // What you are working on comes first in a list.
            keys = [.status(.inProgress), .status(.todo)]
            key = { .status($0.columnStatus(statusBefore)) }
        case .priority:
            keys = Priority.allCases.reversed().map { .priority($0) }
            key = { .priority($0.priority) }
        case .date:
            keys = TodoGroupKey.DateRange.allCases.map { .range($0) }
            key = { .range(TodoGroupKey.range(start: $0.startDate, deadline: $0.deadlineDate, today: today)) }
        case .project:
            let live = projects.sortedByOrder().map(\.recordID)
            keys = [.project(nil)] + live.map { .project($0) }
            let known = Set(live)
            key = { t in .project(t.projectID.flatMap { known.contains($0) ? $0 : nil }) }
        }
        let grouped = Dictionary(grouping: open, by: key)
        return keys.compactMap { k in grouped[k].map { (k, $0) } }
    }

    /// The Upcoming list: a section per day.
    public func groupsByNextDay(after today: LocalDate) -> [(key: TodoGroupKey, todos: [TodoItem])] {
        let grouped = Dictionary(grouping: open) { $0.nextDate(after: today).day }
        return grouped.keys.sorted().map { (.day($0), grouped[$0]!) }
    }

    /// The Logbook, newest first: today, yesterday, then a section per month.
    public func groupsByCompletion(today: LocalDate) -> [(key: TodoGroupKey, todos: [TodoItem])] {
        let recent = [today, today.adding(days: -1)]
        var out: [(key: TodoGroupKey, todos: [TodoItem])] = []
        for t in open {
            let day = t.completedDay ?? today
            let key: TodoGroupKey = recent.contains(day) ? .day(day) : .month(CalendarMonth(day))
            if out.last?.key == key { out[out.count - 1].todos.append(t) } else { out.append((key, [t])) }
        }
        return out
    }
}

extension TodoItem {
    /// The day it was completed (or cancelled).
    public var completedDay: LocalDate? { isOpen ? nil : LocalDate(completedAt ?? updated) }

    /// Where it is on a board by status. A todo completed a moment ago stays where it was until it leaves.
    func columnStatus(_ before: [String: TodoStatus]) -> TodoStatus {
        isOpen ? status : before[recordID] ?? .todo
    }
}

// MARK: - Board

/// One column of a board.
public struct BoardColumn: Identifiable {
    public var key: TodoGroupKey
    public var todos: [TodoItem]
    /// Completed longer ago than the column shows, newest first.
    public var older: [TodoItem] = []
    public var id: TodoGroupKey { key }

    public init(key: TodoGroupKey, todos: [TodoItem], older: [TodoItem] = []) {
        self.key = key
        self.todos = todos
        self.older = older
    }

    /// Its todos are open and in the board's order, so a dropped card gets the place it is dropped at.
    public var isOrdered: Bool { key != .status(.done) }
}

extension TodoArrangement {
    /// The columns of a board. Cancelled todos are never on it, and completed ones only for `recentDays`.
    ///
    /// - Parameter projects: columns of a board by project that show even when empty (an area's projects);
    ///   others appear when they have todos.
    public func columns(by grouping: TodoViewOptions.Grouping, showsCompleted: Bool, projects: [ProjectItem] = [],
                        alwaysShown: Set<String> = [], today: LocalDate, statusBefore: [String: TodoStatus] = [:]) -> [BoardColumn] {
        let since = today.adding(days: 1 - Self.recentDays)
        let done = showsCompleted ? completed.filter { $0.status == .done } : []
        let recent = done.filter { $0.completedDay.map { $0 >= since } == true }

        switch grouping {
        case .priority:
            return Priority.allCases.reversed().map { p in
                BoardColumn(key: .priority(p), todos: open.filter { $0.priority == p } + recent.filter { $0.priority == p })
            }
        case .project:
            let live = projects.sortedByOrder().map(\.recordID)
            let known = Set(live)
            let grouped = Dictionary(grouping: open + recent) { t in t.projectID.flatMap { known.contains($0) ? $0 : nil } }
            var out = live.filter { grouped[$0] != nil || alwaysShown.contains($0) }.map {
                BoardColumn(key: .project($0), todos: grouped[$0] ?? [])
            }
            if let loose = grouped[nil] { out.insert(BoardColumn(key: .project(nil), todos: loose), at: 0) }
            return out
        case .none, .status, .date:
            var out = [TodoStatus.todo, .inProgress].map { s in
                BoardColumn(key: .status(s), todos: open.filter { $0.columnStatus(statusBefore) == s })
            }
            if showsCompleted {
                out.append(BoardColumn(key: .status(.done), todos: recent, older: Array(done.dropFirst(recent.count))))
            }
            return out
        }
    }
}

/// A section of a board: the part of every column that is in it.
public struct BoardLane: Identifiable {
    /// The section's ID; "" is "Other", for todos in no section.
    public var id: String
    /// Its cards, column by column, in the order of the board's columns.
    public var columns: [BoardColumn]

    public static let other = ""
    public var count: Int { columns.reduce(0) { $0 + $1.todos.count } }
}

extension [BoardColumn] {
    /// Splits the columns into the sections, then "Other". Sections without todos stay, to drop cards on.
    ///
    /// - Parameter sections: the IDs of the live sections, in order. A todo in any other one is in "Other".
    public func lanes(in sections: [String]) -> [BoardLane] {
        let known = Set(sections)
        func lane(_ todo: TodoItem) -> String {
            todo.sectionID.flatMap { known.contains($0) ? $0 : nil } ?? BoardLane.other
        }
        let split = map { (todos: Dictionary(grouping: $0.todos, by: lane), older: Dictionary(grouping: $0.older, by: lane)) }
        return (sections + [BoardLane.other]).map { id in
            BoardLane(id: id, columns: zip(self, split).map { column, parts in
                BoardColumn(key: column.key, todos: parts.todos[id] ?? [], older: parts.older[id] ?? [])
            })
        }
    }
}

extension IndexStore {
    /// Puts a todo at `index` among the others shown in a list or column, and changes it in the same save, so a
    /// move to another column writes one file.
    ///
    /// - Parameter others: the shown todos without this one, in order.
    /// - Parameter index: nil keeps its place in the manual order.
    public func place(_ id: String, at index: Int?, among others: [String], now: Date = .now, _ change: (inout Todo) -> Void = { _ in }) throws {
        guard let index else {
            try update(Todo.self, id: id, now: now, change)
            return
        }
        var ids = others.filter { $0 != id }
        let at = min(max(index, 0), ids.count)
        ids.insert(id, at: at)
        var keys: [String] = []
        for i in ids { keys.append(try record(Todo.self, id: i)?.order ?? FractionalIndex.first) }
        var new = FractionalIndex.rekey(keys, moved: [at])
        let mine = new.removeValue(forKey: at)
        try update(Todo.self, id: id, now: now) { t in
            change(&t)
            if let mine { t.order = mine }
        }
        for (i, key) in new { try update(Todo.self, id: ids[i], now: now) { $0.order = key } }
    }
}

// MARK: - Calendar

/// A todo on one day of the calendar.
public struct CalendarEntry: Identifiable {
    public enum Kind: Int, Sendable {
        /// Its deadline, as a flag.
        case deadline
        /// The day you plan to do it.
        case start
        /// A day a repeating todo will be due again, worked out from its rule. Only the next one exists as a todo.
        case repeated
    }

    public var kind: Kind
    public var todo: TodoItem
    public var day: LocalDate
    public var time: LocalTime?
    /// A start on the day of the deadline: one entry stands for both.
    public var isDue = false

    public var id: String { "\(todo.recordID)/\(kind.rawValue)/\(day)" }
}

/// Todos by day, for a range of days.
public struct TodoCalendar {
    public private(set) var days: [LocalDate: [CalendarEntry]] = [:]
    /// Open todos with neither a start date nor a deadline, and not put off to Someday.
    public private(set) var undated: [TodoItem] = []

    public subscript(_ day: LocalDate) -> [CalendarEntry] { days[day] ?? [] }

    /// - Parameter rules: the rules of the repeating todos, by ID.
    public init(open: [TodoItem], completed: [TodoItem] = [], rules: [String: Recurrence] = [:], in range: ClosedRange<LocalDate>,
                today: LocalDate, calendar: Calendar = .current) {
        for t in open + completed {
            let start = t.startDate, deadline = t.deadlineDate
            if start == nil && deadline == nil {
                if t.isOpen && !t.someday { undated.append(t) }
                continue
            }
            if let start, range.contains(start.day) {
                add(CalendarEntry(kind: .start, todo: t, day: start.day, time: start.time, isDue: deadline?.day == start.day))
            }
            if let deadline, range.contains(deadline.day), deadline.day != start?.day {
                add(CalendarEntry(kind: .deadline, todo: t, day: deadline.day, time: deadline.time))
            }
            // Counted from completion, the next date is not known before then.
            if t.isOpen, let rule = rules[t.recordID], !rule.afterCompletion, let anchor = start ?? deadline {
                var last = max(anchor.day, today, range.lowerBound.adding(days: -1, calendar: calendar))
                while true {
                    let next = rule.next(anchor: anchor.day, completed: last, calendar: calendar)
                    guard next <= range.upperBound, next > last else { break }
                    add(CalendarEntry(kind: .repeated, todo: t, day: next, time: anchor.time))
                    last = next
                }
            }
        }
        for day in days.keys { days[day]!.sort(by: Self.comesFirst) }
    }

    private mutating func add(_ e: CalendarEntry) { days[e.day, default: []].append(e) }

    /// Open before done, real before repeated, all-day before timed; then by time, deadlines first, and manual order.
    private static func comesFirst(_ a: CalendarEntry, _ b: CalendarEntry) -> Bool {
        if a.todo.isOpen != b.todo.isOpen { return a.todo.isOpen }
        if (a.kind == .repeated) != (b.kind == .repeated) { return b.kind == .repeated }
        if a.time != b.time {
            guard let x = a.time else { return true }
            guard let y = b.time else { return false }
            return x < y
        }
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        return (a.todo.order, a.todo.recordID) < (b.todo.order, b.todo.recordID)
    }
}
