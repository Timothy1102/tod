import Foundation

// MARK: - Note

public struct Note: NotebookRecord {
    public static let kind = RecordKind.note
    public static let knownKeys = ["id", "type", "title", "created", "updated", "folder", "tags", "pinned", "archived",
                                   "daily", "template", "deleted"]

    public var id: String
    public var title: String
    public var created: Date
    public var updated: Date
    public var folder: String?
    public var tags: [String]
    public var pinned: Bool
    public var archived: Bool
    public var deleted: Date?
    /// Set on a daily note: the day it is for (`daily: 2026-12-21`).
    public var daily: LocalDate?
    /// Set on a template (`template: true`, or `template: daily` for the one daily notes start from).
    public var template: TemplateKind?
    /// Markdown.
    public var body: String
    public var extra: FMMap

    public init(id: String = newRecordID(), title: String = "", body: String = "", folder: String? = nil,
                tags: [String] = [], pinned: Bool = false, archived: Bool = false, now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.title = title
        self.created = t
        self.updated = t
        self.folder = folder
        self.tags = normalizedTags(tags)
        self.pinned = pinned
        self.archived = archived
        self.deleted = nil
        self.daily = nil
        self.template = nil
        self.body = body
        self.extra = FMMap()
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        title = r.string("title") ?? Note.titleFromBody(file.body) ?? ""
        daily = r.string("daily").flatMap { LocalDate($0.trimmingCharacters(in: .whitespaces)) }
        template = file.frontMatter["template"].flatMap(TemplateKind.init)
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        folder = r.nonEmptyString("folder")
        tags = normalizedTags(r.stringArray("tags"))
        pinned = r.bool("pinned")
        archived = r.bool("archived")
        deleted = r.timestamp("deleted")
        body = file.body
        extra = Note.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("type", "note")
        w.set("title", title)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        w.set("folder", folder)
        w.set("tags", tags)
        w.set("pinned", pinned)
        w.set("archived", archived)
        w.setIfPresent("daily", daily?.description)
        if let template { w.set("template", template.value) }
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra), body: body)
    }

    /// First Markdown heading or first non-empty line, for hand-written files without a title.
    static func titleFromBody(_ body: String) -> String? {
        for line in body.split(separator: "\n") {
            var s = line.trimmingCharacters(in: .whitespaces)
            while s.hasPrefix("#") { s.removeFirst() }
            s = s.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { return String(s.prefix(200)) }
        }
        return nil
    }
}

// MARK: - Todo

public enum TodoStatus: String, Sendable, Hashable, CaseIterable, Codable {
    case todo
    case inProgress = "in-progress"
    case done
    case cancelled

    public var isOpen: Bool { self == .todo || self == .inProgress }
}

public enum Priority: String, Sendable, Hashable, CaseIterable, Codable, Comparable {
    case none, low, medium, high

    var rank: Int { Priority.allCases.firstIndex(of: self)! }
    public static func < (a: Priority, b: Priority) -> Bool { a.rank < b.rank }

    /// Accepts short forms used when typing (`med`, `hi`, `!!!`).
    public init?(loose: String) {
        switch loose.lowercased() {
        case "none", "": self = .none
        case "low", "lo", "!": self = .low
        case "medium", "med", "mid", "!!": self = .medium
        case "high", "hi", "!!!": self = .high
        default: return nil
        }
    }
}

public enum ReminderRule: Sendable, Hashable {
    /// At a wall-clock moment (`at: 2026-12-22T09:00`).
    case at(PlanDate)
    /// An ISO 8601 duration before the deadline (`before-deadline: P1D`).
    case beforeDeadline(String)
    /// An ISO 8601 duration before the start date (`before-start: PT1H`).
    case beforeStart(String)

    init?(_ v: FMValue) {
        guard let m = v.mapValue else { return nil }
        let r = FieldReader(fm: m)
        if let at = r.planDate("at") { self = .at(at) }
        else if let d = r.nonEmptyString("before-deadline") { self = .beforeDeadline(d) }
        else if let d = r.nonEmptyString("before-start") { self = .beforeStart(d) }
        else { return nil }
    }

    var value: FMValue {
        switch self {
        case .at(let d): .map(["at": .string(d.description)])
        case .beforeDeadline(let d): .map(["before-deadline": .string(d)])
        case .beforeStart(let d): .map(["before-start": .string(d)])
        }
    }
}

/// Where a todo came from: a checklist line in a note (`^block-id`).
public struct TodoSource: Sendable, Hashable {
    public var note: String
    public var block: String?

    public init(note: String, block: String? = nil) {
        self.note = note
        self.block = block
    }
}

public struct Todo: NotebookRecord {
    public static let kind = RecordKind.todo
    public static let knownKeys = [
        "id", "type", "title", "status", "priority", "start", "deadline", "someday", "project", "parent",
        "tags", "reminders", "recurrence", "order", "source", "created", "updated", "completed", "deleted",
        "comments", "section",
    ]

    public var id: String
    public var title: String
    public var status: TodoStatus
    public var priority: Priority
    /// When you plan to do it.
    public var start: PlanDate?
    /// When it's due.
    public var deadline: PlanDate?
    public var someday: Bool
    public var project: String?
    /// Set for subtasks.
    public var parent: String?
    public var tags: [String]
    public var reminders: [ReminderRule]
    /// The repeat rule as raw front matter (read it with `repeats`), so one this version can't read is kept.
    public var recurrence: FMValue
    /// Fractional index for manual ordering.
    public var order: String
    public var source: TodoSource?
    public var created: Date
    public var updated: Date
    public var completed: Date?
    public var deleted: Date?
    /// Oldest first.
    public var comments: [TodoComment]
    /// The board section it is in (`BoardSection`). Nil, or one that is gone, is "Other".
    public var section: String?
    /// Markdown notes.
    public var body: String
    public var extra: FMMap

    public init(id: String = newRecordID(), title: String = "", status: TodoStatus = .todo, priority: Priority = .none,
                start: PlanDate? = nil, deadline: PlanDate? = nil, someday: Bool = false, project: String? = nil,
                parent: String? = nil, tags: [String] = [], reminders: [ReminderRule] = [], order: String = FractionalIndex.first,
                body: String = "", now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.title = title
        self.status = status
        self.priority = priority
        self.start = start
        self.deadline = deadline
        self.someday = someday
        self.project = project
        self.parent = parent
        self.tags = normalizedTags(tags)
        self.reminders = reminders
        self.recurrence = .null
        self.order = order
        self.source = nil
        self.created = t
        self.updated = t
        self.completed = status.isOpen ? nil : t
        self.deleted = nil
        self.comments = []
        self.section = nil
        self.body = body
        self.extra = FMMap()
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        title = r.string("title") ?? ""
        status = r.string("status").flatMap { TodoStatus(rawValue: $0.lowercased()) } ?? .todo
        priority = r.string("priority").flatMap(Priority.init(loose:)) ?? .none
        start = r.planDate("start")
        deadline = r.planDate("deadline")
        someday = r.bool("someday")
        project = r.nonEmptyString("project")
        parent = r.nonEmptyString("parent")
        tags = normalizedTags(r.stringArray("tags"))
        reminders = file.frontMatter["reminders"]?.arrayValue?.compactMap(ReminderRule.init) ?? []
        recurrence = file.frontMatter["recurrence"] ?? .null
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        if let m = file.frontMatter["source"]?.mapValue, let note = FieldReader(fm: m).nonEmptyString("note") {
            source = TodoSource(note: note, block: FieldReader(fm: m).nonEmptyString("block"))
        } else {
            source = nil
        }
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        completed = r.timestamp("completed")
        deleted = r.timestamp("deleted")
        comments = TodoComment.list(file.frontMatter["comments"])
        section = r.nonEmptyString("section")
        body = file.body
        extra = Todo.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("type", "todo")
        w.set("title", title)
        w.set("status", status.rawValue)
        w.set("priority", priority.rawValue)
        w.set("start", start)
        w.set("deadline", deadline)
        w.set("someday", someday)
        w.set("project", project)
        w.set("parent", parent)
        w.set("tags", tags)
        w.set("reminders", .array(reminders.map(\.value)))
        w.set("recurrence", recurrence)
        w.set("order", order)
        if let source {
            var m: FMMap = ["note": .string(source.note)]
            if let b = source.block { m["block"] = .string(b) }
            w.set("source", .map(m))
        } else {
            w.set("source", .null)
        }
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        w.set("completed", timestamp: completed)
        if let deleted { w.set("deleted", timestamp: deleted) }
        // Only when there are any, so files without comments stay byte for byte the same.
        if !comments.isEmpty { w.set("comments", .array(comments.map(\.value))) }
        w.setIfPresent("section", section)
        return RecordFile(frontMatter: w.finish(extra: extra), body: body)
    }

    /// Sets status and keeps `completed` consistent with it.
    public mutating func setStatus(_ s: TodoStatus, now: Date = .now) {
        status = s
        completed = s.isOpen ? nil : (completed ?? Timestamp.truncated(now))
    }
}

// MARK: - Project

public struct Project: NotebookRecord {
    public static let kind = RecordKind.project
    public static let knownKeys = ["id", "type", "title", "status", "area", "start", "deadline", "tags", "order",
                                   "created", "updated", "completed", "deleted"]

    public var id: String
    public var title: String
    public var status: TodoStatus
    public var area: String?
    public var start: PlanDate?
    public var deadline: PlanDate?
    public var tags: [String]
    public var order: String
    public var created: Date
    public var updated: Date
    public var completed: Date?
    public var deleted: Date?
    public var body: String
    public var extra: FMMap

    public init(id: String = newRecordID(), title: String = "", area: String? = nil, deadline: PlanDate? = nil,
                order: String = FractionalIndex.first, body: String = "", now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.title = title
        self.status = .todo
        self.area = area
        self.start = nil
        self.deadline = deadline
        self.tags = []
        self.order = order
        self.created = t
        self.updated = t
        self.completed = nil
        self.deleted = nil
        self.body = body
        self.extra = FMMap()
    }

    public init(file: RecordFile, fallbackID: String) {
        let r = FieldReader(fm: file.frontMatter)
        id = r.nonEmptyString("id") ?? fallbackID
        title = r.string("title") ?? ""
        status = r.string("status").flatMap { TodoStatus(rawValue: $0.lowercased()) } ?? .todo
        area = r.nonEmptyString("area")
        start = r.planDate("start")
        deadline = r.planDate("deadline")
        tags = normalizedTags(r.stringArray("tags"))
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        completed = r.timestamp("completed")
        deleted = r.timestamp("deleted")
        body = file.body
        extra = Project.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("type", "project")
        w.set("title", title)
        w.set("status", status.rawValue)
        w.set("area", area)
        w.set("start", start)
        w.set("deadline", deadline)
        w.set("tags", tags)
        w.set("order", order)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        w.set("completed", timestamp: completed)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra), body: body)
    }

    /// `.done` is a completed project, `.cancelled` an archived one. Keeps `completed` consistent.
    public mutating func setStatus(_ s: TodoStatus, now: Date = .now) {
        status = s
        completed = s.isOpen ? nil : (completed ?? Timestamp.truncated(now))
    }
}

// MARK: - Folder (meta/folders/<id>.json)

public struct Folder: NotebookRecord {
    public static let kind = RecordKind.folder
    public static let knownKeys = ["id", "name", "parent", "order", "created", "updated", "deleted"]

    public var id: String
    public var name: String
    public var parent: String?
    public var order: String
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    public init(id: String = newRecordID(), name: String, parent: String? = nil, order: String = FractionalIndex.first, now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.name = name
        self.parent = parent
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
        parent = r.nonEmptyString("parent")
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = Folder.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("name", name)
        w.set("parent", parent)
        w.set("order", order)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}

// MARK: - Area (meta/areas/<id>.json)

public struct Area: NotebookRecord {
    public static let kind = RecordKind.area
    public static let knownKeys = ["id", "name", "order", "created", "updated", "deleted"]

    public var id: String
    public var name: String
    public var order: String
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    public init(id: String = newRecordID(), name: String, order: String = FractionalIndex.first, now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.name = name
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
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = Area.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("name", name)
        w.set("order", order)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}

// MARK: - Board section (meta/sections/<id>.json)

/// A horizontal band across the todo boards, made by the user. The same sections are on every board, and a todo
/// names the one it is in (`Todo.section`), so putting it there writes one file.
public struct BoardSection: NotebookRecord {
    public static let kind = RecordKind.section
    public static let knownKeys = ["id", "name", "order", "created", "updated", "deleted"]

    public var id: String
    public var name: String
    public var order: String
    public var created: Date
    public var updated: Date
    public var deleted: Date?
    public var extra: FMMap

    public init(id: String = newRecordID(), name: String, order: String = FractionalIndex.first, now: Date = .now) {
        let t = Timestamp.truncated(now)
        self.id = id
        self.name = name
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
        order = r.nonEmptyString("order") ?? FractionalIndex.first
        let created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        self.created = created
        updated = r.timestamp("updated") ?? created
        deleted = r.timestamp("deleted")
        extra = BoardSection.unknownKeys(of: file.frontMatter)
    }

    public var file: RecordFile {
        var w = FieldWriter()
        w.set("id", id)
        w.set("name", name)
        w.set("order", order)
        w.set("created", timestamp: created)
        w.set("updated", timestamp: updated)
        if let deleted { w.set("deleted", timestamp: deleted) }
        return RecordFile(frontMatter: w.finish(extra: extra))
    }
}
