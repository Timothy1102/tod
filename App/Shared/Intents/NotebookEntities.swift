import AppIntents
import NotebookCore
import NotebookData
import SwiftData

// Notes and todos as App Intents entities, so Shortcuts, Siri and Spotlight can name and pick them
// (PLAN.md 8.2 item 6). Queries read the index through the app's model.

struct NoteEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Note", numericFormat: "\(placeholder: .int) notes")
    static let defaultQuery = NoteQuery()

    var id: String
    @Property(title: "Title") var title: String
    @Property(title: "Text") var text: String

    init(id: String, title: String, text: String) {
        self.id = id
        self.title = title
        self.text = text
    }

    @MainActor init(_ n: NoteItem) {
        self.init(id: n.recordID, title: n.title.orUntitled(), text: n.plainText)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: text.isEmpty ? nil : "\(String(text.prefix(80)))", image: .init(systemName: "note.text"))
    }
}

struct NoteQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor func entities(for identifiers: [NoteEntity.ID]) async throws -> [NoteEntity] {
        let ids = Set(identifiers)
        return try model.store.context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil }))
            .filter { ids.contains($0.recordID) }
            .map(NoteEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [NoteEntity] {
        Array(try model.store.search(string).notes.prefix(30)).map(NoteEntity.init)
    }

    /// Pinned notes, then the most recently edited.
    @MainActor func suggestedEntities() async throws -> [NoteEntity] {
        var d = FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil && !$0.archived },
                                          sortBy: [SortDescriptor(\.updated, order: .reverse)])
        d.fetchLimit = 30
        let notes = try model.store.context.fetch(d)
        return (notes.filter(\.pinned) + notes.filter { !$0.pinned }).map(NoteEntity.init)
    }
}

struct TodoEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Todo", numericFormat: "\(placeholder: .int) todos")
    static let defaultQuery = TodoQuery()

    var id: String
    @Property(title: "Title") var title: String
    @Property(title: "Completed") var isCompleted: Bool
    @Property(title: "Notes") var notes: String
    var when: String?

    init(id: String, title: String, isCompleted: Bool, notes: String, when: String?) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.notes = notes
        self.when = when
    }

    @MainActor init(_ t: TodoItem) {
        let when = t.deadlineDate.map { String(localized: "Due \($0.displayText)") } ?? t.startDate?.displayText
        self.init(id: t.recordID, title: t.title.orUntitled(), isCompleted: !t.isOpen, notes: t.notes, when: when)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: when.map { "\($0)" },
                              image: .init(systemName: isCompleted ? "checkmark.circle.fill" : "circle"))
    }
}

struct TodoQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor func entities(for identifiers: [TodoEntity.ID]) async throws -> [TodoEntity] {
        let ids = Set(identifiers)
        return try model.store.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil }))
            .filter { ids.contains($0.recordID) }
            .map(TodoEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [TodoEntity] {
        Array(try model.store.search(string).todos.prefix(30)).map(TodoEntity.init)
    }

    /// Today's todos, then the Inbox.
    @MainActor func suggestedEntities() async throws -> [TodoEntity] {
        let open = try model.store.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.isOpen && $0.deletedAt == nil }))
        let today = LocalDate.today()
        return (SmartList.today.filter(open, today: today) + SmartList.inbox.filter(open, today: today)).prefix(30).map(TodoEntity.init)
    }
}

/// The built-in todo lists, for "Show … in Notebook".
enum TodoListChoice: String, AppEnum {
    case inbox, today, upcoming, anytime, someday, logbook

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Todo List")
    static let caseDisplayRepresentations: [TodoListChoice: DisplayRepresentation] = [
        .inbox: DisplayRepresentation(title: "Inbox", image: .init(systemName: "tray")),
        .today: DisplayRepresentation(title: "Today", image: .init(systemName: "star")),
        .upcoming: DisplayRepresentation(title: "Upcoming", image: .init(systemName: "calendar")),
        .anytime: DisplayRepresentation(title: "Anytime", image: .init(systemName: "square.stack")),
        .someday: DisplayRepresentation(title: "Someday", image: .init(systemName: "archivebox")),
        .logbook: DisplayRepresentation(title: "Logbook", image: .init(systemName: "book.closed")),
    ]
}
