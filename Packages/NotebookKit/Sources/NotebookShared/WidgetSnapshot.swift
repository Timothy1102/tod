import Foundation

/// What the widgets show, written by the app into the App Group after changes and sync passes.
///
/// Widgets cannot read the index, so the app hands them this small summary. It holds all open top-level
/// todos (not just today's), for the All Todos widget, and so that a widget that has not been refreshed for
/// a day or two still moves tomorrow's todos into Today at midnight.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public struct Todo: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// Start day, `YYYY-MM-DD`.
        public var start: String?
        /// Deadline day, `YYYY-MM-DD`.
        public var deadline: String?
        /// "17:00" style time of the start or deadline, already formatted for display.
        public var time: String?
        /// 0 none … 3 high.
        public var priority: Int
        public var project: String?
        /// The open project the todo is in.
        public var projectID: String?
        public var someday: Bool?
        /// Manual order key (fractional index; compare as bytes).
        public var order: String

        public init(id: String, title: String, start: String? = nil, deadline: String? = nil, time: String? = nil,
                    priority: Int = 0, project: String? = nil, projectID: String? = nil, someday: Bool? = nil,
                    order: String = "a0") {
            self.id = id
            self.title = title
            self.start = start
            self.deadline = deadline
            self.time = time
            self.priority = priority
            self.project = project
            self.projectID = projectID
            self.someday = someday
            self.order = order
        }

        /// In Today on `day`: started, or due, on or before it.
        public func isToday(_ day: String) -> Bool {
            (start.map { $0 <= day } ?? false) || (deadline.map { $0 <= day } ?? false)
        }

        /// The earlier of the start and deadline days.
        public var firstDay: String? {
            [start, deadline].compactMap { $0 }.min()
        }

        public func isOverdue(_ day: String) -> Bool {
            deadline.map { $0 < day } ?? false
        }
    }

    public struct Project: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    /// The open todos of one project, or (`project` nil) those in none.
    public struct Group: Sendable, Identifiable {
        public var project: Project?
        public var todos: [Todo]

        public var id: String { project?.id ?? "" }
    }

    public struct Note: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var preview: String
        public var updated: Date

        public init(id: String, title: String, preview: String, updated: Date) {
            self.id = id
            self.title = title
            self.preview = preview
            self.updated = updated
        }
    }

    public var generated: Date
    /// False until a sync folder is chosen.
    public var hasFolder: Bool
    public var todos: [Todo]
    /// Open projects in sidebar order. Optional: a file written by an older build has none.
    public var projects: [Project]?
    public var inboxCount: Int
    /// Pinned notes, most recently edited first.
    public var pinnedNotes: [Note]

    public init(generated: Date = .now, hasFolder: Bool = true, todos: [Todo] = [], projects: [Project]? = nil,
                inboxCount: Int = 0, pinnedNotes: [Note] = []) {
        self.generated = generated
        self.hasFolder = hasFolder
        self.todos = todos
        self.projects = projects
        self.inboxCount = inboxCount
        self.pinnedNotes = pinnedNotes
    }

    /// Today's todos on `day` (`YYYY-MM-DD`), overdue first, then in manual order, the way the app's
    /// Today list sorts them. `hiding`: todos completed from a widget but not yet applied by the app.
    public func today(on day: String, hiding: Set<String> = []) -> [Todo] {
        todos.filter { $0.isToday(day) && !hiding.contains($0.id) }.sorted { a, b in
            let ao = a.isOverdue(day), bo = b.isOverdue(day)
            if ao != bo { return ao }
            return a.order != b.order ? Array(a.order.utf8).lexicographicallyPrecedes(b.order.utf8) : a.id < b.id
        }
    }

    /// Todos dated after `day`, up to `last`, soonest first, then in manual order.
    public func upcoming(after day: String, through last: String, hiding: Set<String> = []) -> [Todo] {
        todos.filter { t in !t.isToday(day) && t.firstDay.map { $0 <= last } == true && !hiding.contains(t.id) }.sorted { a, b in
            if a.firstDay != b.firstDay { return a.firstDay! < b.firstDay! }
            return a.order != b.order ? Array(a.order.utf8).lexicographicallyPrecedes(b.order.utf8) : a.id < b.id
        }
    }

    /// Every open todo by project: first those in no project, then the projects in sidebar order, each in
    /// manual order with Someday last. Empty groups are left out. `projectID`: only that project.
    public func groups(projectID: String? = nil, hiding: Set<String> = []) -> [Group] {
        let open = todos.filter { !hiding.contains($0.id) }.sorted { a, b in
            let al = a.someday == true, bl = b.someday == true
            if al != bl { return bl }
            return a.order != b.order ? Array(a.order.utf8).lexicographicallyPrecedes(b.order.utf8) : a.id < b.id
        }
        let byProject = Dictionary(grouping: open) { $0.projectID ?? "" }
        let all = [Group(project: nil, todos: byProject[""] ?? [])]
            + (projects ?? []).map { Group(project: $0, todos: byProject[$0.id] ?? []) }
        return all.filter { !$0.todos.isEmpty && (projectID == nil || $0.project?.id == projectID) }
    }

    /// `YYYY-MM-DD` for `date` in the current calendar.
    public static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    // MARK: File

    public static let fileName = "widget-snapshot.json"

    public static func fileURL() -> URL? {
        SharedContainer.url()?.appending(path: fileName)
    }

    public static func load(from url: URL? = fileURL()) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Writes the snapshot if its content (ignoring `generated`) differs from the file's. Returns whether it wrote.
    @discardableResult
    public func save(to url: URL? = WidgetSnapshot.fileURL()) throws -> Bool {
        guard let url else { return false }
        if var old = Self.load(from: url) {
            old.generated = generated
            if old == self { return false }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: url, options: .atomic)
        return true
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// Widget kinds, shared so the app can reload a specific widget.
public enum WidgetKind {
    public static let today = "Today"
    public static let quickAdd = "QuickAdd"
    public static let pinnedNote = "PinnedNote"
    public static let allTodos = "AllTodos"
}
