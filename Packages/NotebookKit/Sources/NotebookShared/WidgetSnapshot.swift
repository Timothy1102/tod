import Foundation

/// What the widgets show, written by the app into the App Group after changes and sync passes.
///
/// Widgets cannot read the index, so the app hands them this small summary. It holds open todos dated
/// up to a week ahead (not just today's), so a widget that has not been refreshed for a day or two
/// still moves tomorrow's todos into Today at midnight.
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
        /// Manual order key (fractional index; compare as bytes).
        public var order: String

        public init(id: String, title: String, start: String? = nil, deadline: String? = nil, time: String? = nil,
                    priority: Int = 0, project: String? = nil, order: String = "a0") {
            self.id = id
            self.title = title
            self.start = start
            self.deadline = deadline
            self.time = time
            self.priority = priority
            self.project = project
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
    public var inboxCount: Int
    /// Pinned notes, most recently edited first.
    public var pinnedNotes: [Note]

    public init(generated: Date = .now, hasFolder: Bool = true, todos: [Todo] = [], inboxCount: Int = 0, pinnedNotes: [Note] = []) {
        self.generated = generated
        self.hasFolder = hasFolder
        self.todos = todos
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

    /// Dated todos not yet in Today on `day`, soonest first, then in manual order.
    public func upcoming(after day: String, hiding: Set<String> = []) -> [Todo] {
        todos.filter { !$0.isToday(day) && $0.firstDay != nil && !hiding.contains($0.id) }.sorted { a, b in
            if a.firstDay != b.firstDay { return a.firstDay! < b.firstDay! }
            return a.order != b.order ? Array(a.order.utf8).lexicographicallyPrecedes(b.order.utf8) : a.id < b.id
        }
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
}
