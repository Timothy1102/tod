import Foundation
import NotebookCore
import SwiftData

// The local index. Everything here can be deleted and rebuilt from the sync folder.
//
// `RecordEntry` is the source of truth inside the index: the record's current content
// plus what the sync engine needs. The `*Item` models are query-friendly projections of it
// that the UI reads with `@Query`; they are rewritten whenever the entry changes.
//
// A list can still hold an item for a moment after its record was removed (its file is gone, or the
// trash was emptied on another device). SwiftData then still answers for plain values, but reading a
// stored array stops the app. So the arrays stay inside this module, and views read the safe
// versions at the end of this file.

@Model
public final class RecordEntry {
    /// "note/<id>"
    @Attribute(.unique) public var key: String
    public var kindRaw: String
    public var recordID: String
    /// Encoded current content (same bytes the file would contain).
    public var content: Data
    public var isDirty: Bool
    public var syncedHash: String?
    public var syncedSnapshot: Data?
    public var stampModified: Date?
    public var stampSize: Int?
    /// Mirrors the tombstone, for the purge query.
    public var deletedAt: Date?

    init(path: RecordPath, content: Data) {
        key = Self.key(path)
        kindRaw = path.kind.rawValue
        recordID = path.id
        self.content = content
        isDirty = false
    }

    static func key(_ p: RecordPath) -> String { "\(p.kind.rawValue)/\(p.id)" }

    var path: RecordPath { RecordPath(RecordKind(rawValue: kindRaw) ?? .note, recordID) }
}

@Model
public final class RecordVersion {
    public var key: String
    public var date: Date
    public var reasonRaw: String
    public var content: Data
    /// A conflict version the user has looked at (or dismissed); unseen ones badge the record.
    public var seen: Bool = false

    init(key: String, date: Date, reason: String, content: Data) {
        self.key = key
        self.date = date
        self.reasonRaw = reason
        self.content = content
    }
}

@Model
public final class NoteItem {
    @Attribute(.unique) public var recordID: String
    public var title: String
    public var folderID: String?
    /// Read `tagNames` instead where the item may be on screen.
    var tags: [String]
    public var pinned: Bool
    public var archived: Bool
    public var deletedAt: Date?
    public var created: Date
    public var updated: Date
    public var body: String
    public var plainText: String
    public var preview: String
    /// What the note links to (`NoteLinks.References.keys`): `id:<note id>` and `title:<lowercased [[title]]>`.
    /// Read `linkKeys` instead where the item may be on screen.
    var links: [String] = []
    /// The tags as one text the database can search: lowercased, each between line breaks (see `tagKey`).
    public var tagText: String = ""
    /// `TemplateKind` raw value; nil for ordinary notes.
    public var templateRaw: String?
    /// The day of a daily note (`2026-12-21`).
    public var daily: String?
    /// `body` is encrypted: `IndexStore.readableText(of:)` reads it. What is derived from the text is empty.
    public var isLocked: Bool = false

    init(_ n: Note) {
        recordID = n.id
        title = n.title; folderID = nil; tags = []; pinned = false; archived = false
        created = n.created; updated = n.updated; body = ""; plainText = ""; preview = ""
        update(n)
    }

    func update(_ n: Note) {
        title = n.title
        folderID = n.folder
        tags = n.tags
        tagText = n.tags.isEmpty ? "" : "\n" + n.tags.map { $0.lowercased() }.joined(separator: "\n") + "\n"
        pinned = n.pinned
        archived = n.archived
        deletedAt = n.deleted
        created = n.created
        updated = n.updated
        body = n.body
        isLocked = n.isLocked
        let text = isLocked ? "" : n.body
        plainText = PlainText.from(markdown: text)
        preview = PlainText.preview(plainText: plainText, title: n.title)
        let keys = NoteLinks.references(inMarkdown: text).keys
        if links != keys { links = keys }
        templateRaw = n.template?.rawValue
        daily = n.daily?.description
    }

    public var template: TemplateKind? { templateRaw.flatMap(TemplateKind.init(rawValue:)) }
    public var isTemplate: Bool { templateRaw != nil }

    /// What `tagText` contains when the note has this tag.
    public static func tagKey(_ tag: String) -> String { "\n" + tag.lowercased() + "\n" }
    public var dailyDate: LocalDate? { daily.flatMap(LocalDate.init) }
}

@Model
public final class TodoItem {
    @Attribute(.unique) public var recordID: String
    public var title: String
    public var statusRaw: String
    public var isOpen: Bool
    public var priorityRaw: String
    /// 0 none … 3 high, for sorting.
    public var priorityRank: Int
    /// `PlanDate` text: sorts correctly as a string ("2026-12-24" < "2026-12-24T17:00").
    public var start: String?
    public var deadline: String?
    public var someday: Bool
    public var projectID: String?
    public var parentID: String?
    /// Read `tagNames` instead where the item may be on screen.
    var tags: [String]
    public var hasReminders: Bool
    public var order: String
    public var completedAt: Date?
    public var deletedAt: Date?
    public var created: Date
    public var updated: Date
    public var notes: String
    /// The note and line (anchor) this todo was made from.
    public var sourceNoteID: String?
    public var sourceAnchor: String?
    public var repeats: Bool = false
    public var commentCount: Int = 0
    /// The comments' text, one after the other, for search.
    public var commentText: String = ""
    /// The links to the pictures in the notes and in the comments, one per line. `notes` and `commentText` are without them.
    var pictures: String = ""
    var commentPictures: String = ""
    /// The board section; may name one that is gone.
    public var sectionID: String?

    init(_ t: Todo) {
        recordID = t.id
        title = ""; statusRaw = ""; isOpen = true; priorityRaw = ""; priorityRank = 0; someday = false
        tags = []; hasReminders = false; order = ""; created = t.created; updated = t.updated; notes = ""
        update(t)
    }

    func update(_ t: Todo) {
        title = t.title
        statusRaw = t.status.rawValue
        isOpen = t.status.isOpen
        priorityRaw = t.priority.rawValue
        priorityRank = Priority.allCases.firstIndex(of: t.priority) ?? 0
        start = t.start?.description
        deadline = t.deadline?.description
        someday = t.someday
        projectID = t.project
        parentID = t.parent
        tags = t.tags
        hasReminders = !t.reminders.isEmpty
        order = t.order
        completedAt = t.completed
        deletedAt = t.deleted
        created = t.created
        updated = t.updated
        let content = t.notes, comments = t.comments.map(\.content)
        notes = content.text
        pictures = content.sources.joined(separator: "\n")
        sourceNoteID = t.source?.note
        sourceAnchor = t.source?.block
        repeats = t.repeats != nil
        commentCount = t.comments.count
        commentText = comments.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        commentPictures = comments.flatMap(\.sources).joined(separator: "\n")
        sectionID = t.section
    }

    public var pictureSources: [String] { pictures.split(separator: "\n").map(String.init) }
    public var commentPictureSources: [String] { commentPictures.split(separator: "\n").map(String.init) }

    public var status: TodoStatus { TodoStatus(rawValue: statusRaw) ?? .todo }
    public var priority: Priority { Priority(rawValue: priorityRaw) ?? .none }
    public var startDate: PlanDate? { start.flatMap(PlanDate.init) }
    public var deadlineDate: PlanDate? { deadline.flatMap(PlanDate.init) }
}

@Model
public final class ProjectItem {
    @Attribute(.unique) public var recordID: String
    public var title: String
    public var statusRaw: String
    public var areaID: String?
    public var deadline: String?
    /// Read `tagNames` instead where the item may be on screen.
    var tags: [String]
    public var order: String
    public var deletedAt: Date?
    public var created: Date
    public var updated: Date
    public var notes: String
    public var completedAt: Date?

    init(_ p: Project) {
        recordID = p.id
        title = ""; statusRaw = ""; tags = []; order = ""; created = p.created; updated = p.updated; notes = ""
        update(p)
    }

    func update(_ p: Project) {
        title = p.title
        statusRaw = p.status.rawValue
        areaID = p.area
        deadline = p.deadline?.description
        tags = p.tags
        order = p.order
        deletedAt = p.deleted
        created = p.created
        updated = p.updated
        notes = p.body
        completedAt = p.completed
    }

    public var status: TodoStatus { TodoStatus(rawValue: statusRaw) ?? .todo }
    /// Neither completed nor archived: it is in the sidebar and todos can be put into it.
    public var isOpen: Bool { status.isOpen }
    public var deadlineDate: PlanDate? { deadline.flatMap(PlanDate.init) }
    public func isOverdue(today: LocalDate) -> Bool { isOpen && (deadlineDate.map { $0.day < today } ?? false) }
}

@Model
public final class FolderItem {
    @Attribute(.unique) public var recordID: String
    public var name: String
    public var parentID: String?
    public var order: String
    public var deletedAt: Date?

    init(_ f: Folder) {
        recordID = f.id
        name = ""; order = ""
        update(f)
    }

    func update(_ f: Folder) {
        name = f.name
        parentID = f.parent
        order = f.order
        deletedAt = f.deleted
    }
}

@Model
public final class AreaItem {
    @Attribute(.unique) public var recordID: String
    public var name: String
    public var order: String
    public var deletedAt: Date?

    init(_ a: Area) {
        recordID = a.id
        name = ""; order = ""
        update(a)
    }

    func update(_ a: Area) {
        name = a.name
        order = a.order
        deletedAt = a.deleted
    }
}

@Model
public final class FilterItem {
    @Attribute(.unique) public var recordID: String
    public var name: String
    public var order: String
    public var deletedAt: Date?
    /// The encoded record.
    public var content: Data

    init(_ f: SavedFilter) {
        recordID = f.id
        name = ""; order = ""; content = Data()
        update(f)
    }

    func update(_ f: SavedFilter) {
        name = f.name
        order = f.order
        deletedAt = f.deleted
        content = f.encoded()
    }

    public var saved: SavedFilter {
        (try? SavedFilter.decode(content, fallbackID: recordID)) ?? SavedFilter(id: recordID, name: name)
    }
}

@Model
public final class BoardSectionItem {
    @Attribute(.unique) public var recordID: String
    public var name: String
    public var order: String
    public var deletedAt: Date?

    init(_ s: BoardSection) {
        recordID = s.id
        name = ""; order = ""
        update(s)
    }

    func update(_ s: BoardSection) {
        name = s.name
        order = s.order
        deletedAt = s.deleted
    }
}

// MARK: - Arrays that are safe to read after a record was removed

extension PersistentModel {
    /// The record was removed from the index while something still held on to this item.
    var isGone: Bool { modelContext == nil }
}

extension NoteItem {
    public var tagNames: [String] { isGone ? [] : tags }
    var linkKeys: [String] { isGone ? [] : links }
}

extension TodoItem {
    public var tagNames: [String] { isGone ? [] : tags }
}

extension ProjectItem {
    public var tagNames: [String] { isGone ? [] : tags }
}
