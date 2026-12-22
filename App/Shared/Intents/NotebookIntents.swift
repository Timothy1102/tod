import AppIntents
import NotebookCore
import NotebookData
import NotebookShared

// Shortcuts actions, Siri, the Action Button (PLAN.md 3.3). They run in the app's own process, so they
// edit the index like the UI does; the edit is then written to the folder by the usual sync.

struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Todo"
    static let description = IntentDescription("Adds a todo. Dates, times, #tags, !priority and @project in the text are understood, as in quick add (for example “Call the bank tomorrow 5pm !high”).")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Todo", requestValueDialog: "What do you need to do?")
    var text: String

    @Parameter(title: "Notes", default: "")
    var notes: String

    @Parameter(title: "List", default: .inbox)
    var list: TodoListChoice

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to \(\.$list)") {
            \.$notes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TodoEntity> & ProvidesDialog {
        guard let id = model.createTodo(title: text, in: .smart(SmartList(rawValue: list.rawValue) ?? .inbox)) else {
            throw IntentError.failed(model.errorMessage ?? String(localized: "The todo could not be added."))
        }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { model.update(Todo.self, id: id) { $0.body = notes + "\n" } }
        await model.writeToFolder()
        let entity = try await TodoQuery().entities(for: [id]).first ?? TodoEntity(id: id, title: text, isCompleted: false, notes: notes, when: nil)
        return .result(value: entity, dialog: "Added “\(entity.title)”.")
    }
}

struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note"
    static let description = IntentDescription("Creates a note.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Title", requestValueDialog: "What should the note be called?")
    var title: String

    @Parameter(title: "Text", default: "", inputOptions: String.IntentInputOptions(multiline: true))
    var body: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("New note \(\.$title)") {
            \.$body
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> & ProvidesDialog {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = Note(title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: text.isEmpty ? "" : text + "\n")
        do {
            try model.store.save(note)
        } catch {
            throw IntentError.failed(error.localizedDescription)
        }
        await model.writeToFolder()
        return .result(value: NoteEntity(id: note.id, title: note.title.orUntitled(), text: text), dialog: "Created “\(note.title.orUntitled())”.")
    }
}

struct AppendToNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Append to Note"
    static let description = IntentDescription("Adds text at the end of a note, as a new paragraph.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Note")
    var note: NoteEntity

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "What should be added?")
    var text: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Append \(\.$text) to \(\.$note)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let found: Bool
        do {
            found = try model.store.append(text, toNote: note.id)
        } catch {
            throw IntentError.failed(error.localizedDescription)
        }
        guard found else { throw IntentError.notFound }
        await model.writeToFolder()
        return .result(dialog: "Added to “\(note.title)”.")
    }
}

struct AppendToDailyNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Append to Today’s Note"
    static let description = IntentDescription("Adds text at the end of today’s daily note (made if needed), as a new paragraph.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "What should be added?")
    var text: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Append \(\.$text) to today’s note")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let note = try model.store.dailyNote(for: .today())
            _ = try model.store.append(text, toNote: note.id)
        } catch {
            throw IntentError.failed(error.localizedDescription)
        }
        await model.writeToFolder()
        return .result(dialog: "Added to today’s note.")
    }
}

struct OpenDailyNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today’s Note"
    static let description = IntentDescription("Opens today’s daily note, making it if needed.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(DeepLink.daily)
        return .result()
    }
}

struct CompleteTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Todo"
    static let description = IntentDescription("Marks a todo as done.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Todo")
    var todo: TodoEntity

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Complete \(\.$todo)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (try? model.store.record(Todo.self, id: todo.id)) != nil else { throw IntentError.notFound }
        model.setTodoDone(todo.id, true)
        await model.writeToFolder()
        return .result(dialog: "Completed “\(todo.title)”.")
    }
}

struct OpenNoteIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Note"
    static let description = IntentDescription("Opens a note in Notebook.")

    @Parameter(title: "Note")
    var target: NoteEntity

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(.note(target.id))
        return .result()
    }
}

struct OpenTodoIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Todo"
    static let description = IntentDescription("Opens a todo in Notebook.")

    @Parameter(title: "Todo")
    var target: TodoEntity

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(.todo(target.id))
        return .result()
    }
}

struct ShowListIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Todo List"
    static let description = IntentDescription("Opens Notebook at Today, the Inbox or another list.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "List", default: .today)
    var list: TodoListChoice

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$list)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(.list(list.rawValue))
        return .result()
    }
}

/// Opens quick add with the keyboard up (iPhone) or the quick-capture panel (Mac). For the Action Button.
struct QuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Add"
    static let description = IntentDescription("Opens Notebook ready to type a new todo.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(.newTodo)
        return .result()
    }
}

struct SearchNotebookIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Notebook"
    static let description = IntentDescription("Opens Notebook's search with the given words.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Search For", requestValueDialog: "What are you looking for?")
    var text: String

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        model.open(.search(text))
        return .result()
    }
}

enum IntentError: LocalizedError {
    case notFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "It is no longer in Notebook.")
        case .failed(let message): message
        }
    }
}

extension AppModel {
    /// Writes edits to the folder now (an intent may run with the app in the background, which iOS
    /// suspends again soon after the intent returns).
    func writeToFolder() async {
        await syncNow(automatic: true)
    }
}

/// Phrases Siri and Spotlight understand without setup; each can also go on the Action Button.
struct NotebookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTodoIntent(),
            phrases: ["Add a todo in \(.applicationName)", "New todo in \(.applicationName)", "Add to my \(.applicationName) inbox"],
            shortTitle: "Add Todo",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: QuickAddIntent(),
            phrases: ["Quick add in \(.applicationName)"],
            shortTitle: "Quick Add",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: NewNoteIntent(),
            phrases: ["New note in \(.applicationName)", "Create a note in \(.applicationName)"],
            shortTitle: "New Note",
            systemImageName: "note.text.badge.plus"
        )
        AppShortcut(
            intent: AppendToNoteIntent(),
            phrases: ["Append to a note in \(.applicationName)", "Add to \(\.$note) in \(.applicationName)"],
            shortTitle: "Append to Note",
            systemImageName: "text.append"
        )
        AppShortcut(
            intent: AppendToDailyNoteIntent(),
            phrases: ["Append to today’s note in \(.applicationName)", "Add to my daily note in \(.applicationName)"],
            shortTitle: "Append to Today’s Note",
            systemImageName: "calendar.badge.plus"
        )
        AppShortcut(
            intent: OpenDailyNoteIntent(),
            phrases: ["Open today’s note in \(.applicationName)", "Show my daily note in \(.applicationName)"],
            shortTitle: "Today’s Note",
            systemImageName: "calendar.day.timeline.left"
        )
        AppShortcut(
            intent: ShowListIntent(),
            phrases: ["Show \(\.$list) in \(.applicationName)", "Open \(\.$list) in \(.applicationName)"],
            shortTitle: "Show List",
            systemImageName: "star"
        )
        AppShortcut(
            intent: SearchNotebookIntent(),
            phrases: ["Search \(.applicationName)"],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
    }
}
