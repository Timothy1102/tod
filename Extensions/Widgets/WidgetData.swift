import AppIntents
import NotebookShared
import WidgetKit

// The widgets cannot see the index or the sync folder. They read the snapshot the app writes into the
// App Group, and their buttons leave actions in the shared inbox for the app to apply.

struct NotebookEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    /// Completed from a widget, not yet applied by the app: hidden already.
    let hidden: Set<String>

    var day: String { WidgetSnapshot.dayString(date) }
    var today: [WidgetSnapshot.Todo] { snapshot?.today(on: day, hiding: hidden) ?? [] }
    /// The seven days after `day`.
    var upcoming: [WidgetSnapshot.Todo] {
        let last = Calendar.current.date(byAdding: .day, value: 7, to: date) ?? date
        return snapshot?.upcoming(after: day, through: WidgetSnapshot.dayString(last), hiding: hidden) ?? []
    }

    static func load(at date: Date = .now) -> NotebookEntry {
        NotebookEntry(date: date, snapshot: WidgetSnapshot.load(), hidden: SharedInbox.appGroup()?.pendingCompletions() ?? [])
    }

    static let preview = NotebookEntry(
        date: .now,
        snapshot: WidgetSnapshot(
            todos: [
                .init(id: "1", title: "Call the bank", deadline: WidgetSnapshot.dayString(.now.addingTimeInterval(-86400)), priority: 3),
                .init(id: "2", title: "Review the launch plan", start: WidgetSnapshot.dayString(.now), time: "10:00", project: "Launch", projectID: "p"),
                .init(id: "3", title: "Buy stamps", start: WidgetSnapshot.dayString(.now)),
                .init(id: "4", title: "Book the room", start: WidgetSnapshot.dayString(.now)),
                .init(id: "5", title: "Send the invoice", deadline: WidgetSnapshot.dayString(.now.addingTimeInterval(86400))),
                .init(id: "6", title: "Plan the offsite", start: WidgetSnapshot.dayString(.now.addingTimeInterval(3 * 86400))),
            ],
            projects: [.init(id: "p", title: "Launch")],
            inboxCount: 2,
            pinnedNotes: [.init(id: "n", title: "Meeting notes", preview: "Discussed the launch plan and who follows up.", updated: .now)]
        ),
        hidden: []
    )
}

/// Timeline entries for today and the next two days, starting at midnight, so Today moves on even if the
/// app does not run. The first entry is dated at the start of today rather than "now": after a tap on a
/// widget button the system shows the entry current at the moment of the tap, and an entry dated a few
/// milliseconds later would leave the old content on screen.
func dailyTimeline(_ make: (Date) -> NotebookEntry) -> Timeline<NotebookEntry> {
    let cal = Calendar.current
    var next = cal.startOfDay(for: .now)
    var dates = [next]
    for _ in 0..<2 {
        next = cal.date(byAdding: .day, value: 1, to: next)!
        dates.append(next)
    }
    return Timeline(entries: dates.map(make), policy: .atEnd)
}

struct NotebookProvider: TimelineProvider {
    func placeholder(in context: Context) -> NotebookEntry { .preview }

    func getSnapshot(in context: Context, completion: @escaping (NotebookEntry) -> Void) {
        let entry = NotebookEntry.load()
        completion(context.isPreview && entry.snapshot == nil ? .preview : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NotebookEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let hidden = SharedInbox.appGroup()?.pendingCompletions() ?? []
        completion(dailyTimeline { NotebookEntry(date: $0, snapshot: snapshot, hidden: hidden) })
    }
}

/// A link into the app, in this build's scheme.
func appLink(_ link: DeepLink) -> URL {
    link.url(scheme: BuildInfo.urlScheme)
}

/// The checkbox in the Today widget. Runs in the widget's process: it queues the completion for the app
/// and hides the todo at once.
struct CompleteTodoFromWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Todo"
    static let isDiscoverable = false

    @Parameter(title: "Todo ID")
    var todoID: String

    init() {}

    init(todoID: String) {
        self.todoID = todoID
    }

    func perform() async throws -> some IntentResult {
        try SharedInbox.appGroup()?.add(.completeTodo(id: todoID))
        // Take it out of the snapshot too, so every widget redraws without it at once (the app rewrites
        // the snapshot when it applies the completion).
        if var snapshot = WidgetSnapshot.load() {
            snapshot.todos.removeAll { $0.id == todoID }
            _ = try? snapshot.save()
        }
        DarwinNotification.post(SharedInbox.didChangeNotification)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Control Center and Lock Screen buttons: open the app at a link.
struct OpenNotebookLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tod"
    static let isDiscoverable = false

    @Parameter(title: "Link")
    var link: String

    init() {}

    init(_ link: DeepLink) {
        self.link = appLink(link).absoluteString
    }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: link) ?? appLink(.list("today"))))
    }
}
