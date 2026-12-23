import Foundation

/// How one list of todos is shown on this device: its layout, grouping, order and quick filters.
///
/// Kept per list and per device (not in the folder): a board that fills the Mac's window may be better as a
/// list on the iPhone.
public struct TodoViewOptions: Codable, Hashable, Sendable {
    public enum Layout: String, Codable, CaseIterable, Sendable {
        case list, board, calendar
    }

    public enum Grouping: String, Codable, CaseIterable, Sendable {
        case none, status, priority, date, project
    }

    public enum CalendarSpan: String, Codable, CaseIterable, Sendable {
        case month, week
    }

    public var layout: Layout
    /// Nil is the list's usual grouping.
    public var listGrouping: Grouping?
    /// What the board's columns are. Nil is the usual: status.
    public var boardGrouping: Grouping?
    /// Nil is the list's usual order.
    public var sort: FilterSort?
    /// The order turned around (latest date first, lowest priority first, …).
    public var reversed: Bool
    /// Nil follows the layout: a board by status has its Done column, lists keep completed todos folded away.
    public var showsCompleted: Bool?
    public var dates: TodoFilter.Dates
    public var priorities: Set<Priority>
    public var tags: [String]
    public var span: CalendarSpan
    /// Calendar: the tray with todos that have no date. Nil shows it where there is room for it.
    public var showsUndated: Bool?
    /// Board: the sections folded away, by ID; "" is "Other".
    public var collapsedSections: [String]

    public init(layout: Layout = .list) {
        self.layout = layout
        reversed = false
        dates = .any
        priorities = []
        tags = []
        span = .month
        collapsedSections = []
    }

    // MARK: Quick filters

    public var isFiltering: Bool { dates != .any || !priorities.isEmpty || !tags.isEmpty }

    /// The quick filters as criteria. Whether completed todos show is decided elsewhere, so they pass.
    public var filter: TodoFilter {
        TodoFilter(tags: tags, priorities: priorities, dates: dates, includesCompleted: true)
    }

    public mutating func clearFilters() {
        dates = .any
        priorities = []
        tags = []
    }

    /// Something other than the layout differs from how the list usually looks.
    public var isCustomized: Bool {
        isFiltering || listGrouping != nil || boardGrouping != nil || sort != nil || reversed || showsCompleted != nil
    }

    /// Back to the usual look, in the same layout.
    public mutating func reset() {
        var new = TodoViewOptions(layout: layout)
        new.span = span
        new.showsUndated = showsUndated
        new.collapsedSections = collapsedSections
        self = new
    }

    // MARK: Stored form

    private enum CodingKeys: String, CodingKey {
        case layout, listGrouping, boardGrouping, sort, reversed, showsCompleted, dates, priorities, tags, span, showsUndated, collapsedSections
    }

    /// Tolerant: a value this version doesn't know falls back to the usual one.
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: RawRepresentable>(_ key: CodingKeys, _ type: T.Type) -> T? where T.RawValue == String {
            (try? c.decodeIfPresent(String.self, forKey: key)).flatMap { $0 }.flatMap(T.init(rawValue:))
        }
        func bool(_ key: CodingKeys) -> Bool? { (try? c.decodeIfPresent(Bool.self, forKey: key)).flatMap { $0 } }
        layout = value(.layout, Layout.self) ?? layout
        listGrouping = value(.listGrouping, Grouping.self)
        boardGrouping = value(.boardGrouping, Grouping.self)
        sort = value(.sort, FilterSort.self)
        reversed = bool(.reversed) ?? reversed
        showsCompleted = bool(.showsCompleted)
        dates = value(.dates, TodoFilter.Dates.self) ?? dates
        priorities = Set(((try? c.decodeIfPresent([String].self, forKey: .priorities)) ?? []).compactMap(Priority.init(rawValue:)))
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        span = value(.span, CalendarSpan.self) ?? span
        showsUndated = bool(.showsUndated)
        collapsedSections = (try? c.decodeIfPresent([String].self, forKey: .collapsedSections)) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(layout.rawValue, forKey: .layout)
        try c.encodeIfPresent(listGrouping?.rawValue, forKey: .listGrouping)
        try c.encodeIfPresent(boardGrouping?.rawValue, forKey: .boardGrouping)
        try c.encodeIfPresent(sort?.rawValue, forKey: .sort)
        try c.encode(reversed, forKey: .reversed)
        try c.encodeIfPresent(showsCompleted, forKey: .showsCompleted)
        try c.encode(dates.rawValue, forKey: .dates)
        try c.encode(priorities.sorted().map(\.rawValue), forKey: .priorities)
        try c.encode(tags, forKey: .tags)
        try c.encode(span.rawValue, forKey: .span)
        try c.encodeIfPresent(showsUndated, forKey: .showsUndated)
        try c.encode(collapsedSections, forKey: .collapsedSections)
    }
}

/// What the todos of one group (a section of a list, a column of a board) have in common.
public enum TodoGroupKey: Hashable, Sendable {
    /// When a todo is next due or planned, for grouping a list.
    public enum DateRange: Int, Hashable, Sendable, CaseIterable {
        case overdue, today, tomorrow, next7Days, later, none
    }

    case all
    case status(TodoStatus)
    case priority(Priority)
    /// Nil: no project.
    case project(String?)
    case range(DateRange)
    case day(LocalDate)
    /// The Logbook: completed in this month.
    case month(CalendarMonth)

    /// What putting a todo into this group changes about it. Dates are set in the calendar instead.
    public func apply(to todo: inout Todo) {
        switch self {
        case .status(let s): if todo.status != s { todo.setStatus(s) }
        case .priority(let p): todo.priority = p
        case .project(let id): todo.project = id
        case .all, .range, .day, .month: break
        }
    }

    /// The range of a todo, by its start date or its deadline, whichever comes first.
    public static func range(start: PlanDate?, deadline: PlanDate?, today: LocalDate, calendar: Calendar = .current) -> DateRange {
        if let deadline, deadline.day < today { return .overdue }
        guard let first = [start?.day, deadline?.day].compactMap({ $0 }).min() else { return .none }
        if first <= today { return .today }
        if first == today.adding(days: 1, calendar: calendar) { return .tomorrow }
        return first <= today.adding(days: 7, calendar: calendar) ? .next7Days : .later
    }
}
