import Foundation

/// Which todos a saved filter shows. Empty criteria don't narrow anything down.
public struct TodoFilter: Sendable, Hashable {
    /// By date: a todo counts by its start date or its deadline, whichever comes first.
    public enum Dates: String, Sendable, Hashable, CaseIterable {
        case any
        /// The deadline has passed.
        case overdue
        /// Today or earlier.
        case today
        /// Up to 7 days from now, earlier dates included.
        case next7Days = "next-7-days"
        /// Up to 30 days from now, earlier dates included.
        case next30Days = "next-30-days"
        /// Neither a start date nor a deadline.
        case none = "no-date"
    }

    public var tags: [String]
    /// Every tag has to be there, rather than any of them.
    public var matchesAllTags: Bool
    public var priorities: Set<Priority>
    /// Project IDs. Together with `areas`: a todo in any of these projects or areas.
    public var projects: [String]
    /// Area IDs: todos in any project of the area.
    public var areas: [String]
    public var dates: Dates
    public var includesCompleted: Bool

    public init(tags: [String] = [], matchesAllTags: Bool = false, priorities: Set<Priority> = [], projects: [String] = [],
                areas: [String] = [], dates: Dates = .any, includesCompleted: Bool = false) {
        self.tags = normalizedTags(tags)
        self.matchesAllTags = matchesAllTags
        self.priorities = priorities
        self.projects = projects
        self.areas = areas
        self.dates = dates
        self.includesCompleted = includesCompleted
    }

    /// - Parameter area: the area of the todo's project.
    public func matches(isOpen: Bool, tags todoTags: [String], priority: Priority, project: String?, area: String?,
                        start: PlanDate?, deadline: PlanDate?, today: LocalDate, calendar: Calendar = .current) -> Bool {
        guard isOpen || includesCompleted else { return false }
        if !priorities.isEmpty, !priorities.contains(priority) { return false }
        if !projects.isEmpty || !areas.isEmpty {
            guard project.map(projects.contains) == true || area.map(areas.contains) == true else { return false }
        }
        if !tags.isEmpty {
            let mine = Set(todoTags.map { $0.lowercased() })
            let hit = { (t: String) in mine.contains(t.lowercased()) }
            guard matchesAllTags ? tags.allSatisfy(hit) : tags.contains(where: hit) else { return false }
        }
        let first = [start?.day, deadline?.day].compactMap { $0 }.min()
        switch dates {
        case .any: return true
        case .overdue: return isOpen && deadline.map { $0.day < today } == true
        case .today: return first.map { $0 <= today } == true
        case .next7Days: return first.map { $0 <= today.adding(days: 7, calendar: calendar) } == true
        case .next30Days: return first.map { $0 <= today.adding(days: 30, calendar: calendar) } == true
        case .none: return first == nil
        }
    }

    /// Gives a todo created while the filter is shown what it needs to appear there, where that is one clear value.
    public func prefill(_ todo: inout Todo, today: LocalDate = .today()) {
        if matchesAllTags { todo.tags = normalizedTags(todo.tags + tags) } else if let t = tags.first { todo.tags = normalizedTags(todo.tags + [t]) }
        if let p = priorities.max(), !priorities.contains(todo.priority) { todo.priority = p }
        if todo.project == nil, let p = projects.first { todo.project = p }
        switch dates {
        case .today, .next7Days, .next30Days: if todo.start == nil && todo.deadline == nil { todo.start = PlanDate(today) }
        case .any, .overdue, .none: break
        }
    }
}

public enum FilterSort: String, Sendable, Hashable, CaseIterable {
    /// Manual order, as in projects.
    case manual
    /// Earliest start or deadline first; undated last.
    case date
    case priority
    case title
    /// Newest first.
    case created
}

/// A saved view of todos (`meta/filters/<id>.json`).
public struct SavedFilter: NotebookRecord {
    public static let kind = RecordKind.filter
    public static let knownKeys = ["id", "name", "tags", "match-all-tags", "priorities", "projects", "areas", "dates", "completed", "sort",
                                   "order", "created", "updated", "deleted"]

    public var id: String
    public var name: String
    public var filter: TodoFilter
    public var sort: FilterSort
    /// Its place in the sidebar.
    public var order: String
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    public init(id: String = newRecordID(), name: String, filter: TodoFilter = TodoFilter(), sort: FilterSort = .date,
                order: String = FractionalIndex.first, now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.name = name
        self.filter = filter
        self.sort = sort
        self.order = order
        self.created = t
        self.updated = t
        self.deleted = nil
        self.extra = FMMap()
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        name = r.string("name") ?? ""
        filter = TodoFilter(
            tags: r.stringArray("tags"),
            matchesAllTags: r.bool("match-all-tags"),
            priorities: Set(r.stringArray("priorities").compactMap(Priority.init(loose:))),
            projects: r.stringArray("projects"),
            areas: r.stringArray("areas"),
            dates: r.string("dates").flatMap { TodoFilter.Dates(rawValue: $0.lowercased()) } ?? .any,
            includesCompleted: r.bool("completed")
        )
        sort = r.string("sort").flatMap { FilterSort(rawValue: $0.lowercased()) } ?? .date
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = SavedFilter.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("name", name)
        w.set("tags", filter.tags)
        w.set("match-all-tags", filter.matchesAllTags)
        w.set("priorities", filter.priorities.sorted().map(\.rawValue))
        w.set("projects", filter.projects)
        w.set("areas", filter.areas)
        w.set("dates", filter.dates.rawValue)
        w.set("completed", filter.includesCompleted)
        w.set("sort", sort.rawValue)
        w.set("order", order)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}

/// Settings that follow you to every device (`meta/settings.json`): one record with a fixed ID.
/// What depends on the screen (text size, line width, light or dark) stays on the device.
public struct NotebookSettings: NotebookRecord {
    public static let kind = RecordKind.settings
    public static let knownKeys = ["id", "accent", "note-font", "created", "updated", "deleted"]
    public static let recordID = "settings"

    public var id: String
    /// Accent colour by name (`purple`); nil follows the system.
    public var accent: String?
    /// Note text: `serif`, `mono` or `rounded`; nil is the system font.
    public var noteFont: String?
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    public init(now: Date = .now) {
        let t = Timestamp.truncated(now)
        id = Self.recordID
        created = t
        updated = t
        extra = FMMap()
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        accent = r.nonEmptyString("accent")
        noteFont = r.nonEmptyString("note-font")
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = Self.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("accent", accent)
        w.set("note-font", noteFont)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}
