import Foundation
import Testing
@testable import NotebookShared

@Suite("Deep links")
struct DeepLinkTests {
    @Test func roundTripsEveryKind() throws {
        let links: [DeepLink] = [.note("7C0E4A1B-1111-2222-3333-444455556666"), .todo("A91B"), .list("today"), .newTodo, .newNote, .search("bank #finance"), .daily]
        for link in links {
            for scheme in [DeepLink.releaseScheme, DeepLink.debugScheme] {
                #expect(DeepLink(url: link.url(scheme: scheme)) == link)
            }
        }
    }

    @Test func readsHandWrittenLinks() throws {
        #expect(DeepLink(url: URL(string: "notebook://note/abc-123")!) == .note("abc-123"))
        #expect(DeepLink(url: URL(string: "NOTEBOOK://Todo/X1")!) == .todo("X1"))
        #expect(DeepLink(url: URL(string: "notebook://new")!) == .newTodo)
        #expect(DeepLink(url: URL(string: "notebook://list/Inbox")!) == .list("inbox"))
        #expect(DeepLink(url: URL(string: "notebook://search")!) == .search(""))
    }

    @Test func refusesOtherLinks() throws {
        #expect(DeepLink(url: URL(string: "https://note/abc")!) == nil)
        #expect(DeepLink(url: URL(string: "notebook://note")!) == nil)
        #expect(DeepLink(url: URL(string: "notebook://note/..%2F..%2Fetc")!) == nil)
        #expect(DeepLink(url: URL(string: "notebook://weird/1")!) == nil)
    }
}

@Suite("Shared inbox")
struct SharedInboxTests {
    func makeInbox() -> SharedInbox {
        SharedInbox(directory: FileManager.default.temporaryDirectory.appending(path: "inbox-\(UUID().uuidString)"))
    }

    @Test func keepsActionsInOrderUntilRemoved() throws {
        let inbox = makeInbox()
        defer { try? FileManager.default.removeItem(at: inbox.directory) }
        #expect(inbox.pending().isEmpty)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        try inbox.add(.addTodo(title: "Read article", notes: "https://example.com", parse: false), now: t0)
        try inbox.add(.completeTodo(id: "T1"), now: t0.addingTimeInterval(5))
        try inbox.add(.createNote(title: "Quote", body: "Some text"), now: t0.addingTimeInterval(2))

        let pending = inbox.pending()
        #expect(pending.map(\.action) == [
            .addTodo(title: "Read article", notes: "https://example.com", parse: false),
            .createNote(title: "Quote", body: "Some text"),
            .completeTodo(id: "T1"),
        ])
        #expect(inbox.pendingCompletions() == ["T1"])

        inbox.remove(pending[0].id)
        #expect(inbox.pending().count == 2)
    }

    @Test func skipsUnreadableFiles() throws {
        let inbox = makeInbox()
        defer { try? FileManager.default.removeItem(at: inbox.directory) }
        try inbox.add(.completeTodo(id: "T1"))
        try Data("not json".utf8).write(to: inbox.directory.appending(path: "junk.json"))
        #expect(inbox.pending().count == 1)
    }
}

@Suite("Widget snapshot")
struct WidgetSnapshotTests {
    let snapshot = WidgetSnapshot(todos: [
        .init(id: "later", title: "Later", start: "2026-12-23", order: "a1"),
        .init(id: "b", title: "Second", start: "2026-12-21", order: "a2"),
        .init(id: "a", title: "First", start: "2026-12-20", order: "a1"),
        .init(id: "due", title: "Overdue", deadline: "2026-12-19", order: "a9"),
        .init(id: "dueToday", title: "Due today", deadline: "2026-12-21", order: "a0"),
        .init(id: "upper", title: "Upper key", start: "2026-12-21", order: "aV"),
        .init(id: "lower", title: "Lower key", start: "2026-12-21", order: "ak"),
    ])

    @Test func todayIsOverdueFirstThenManualOrder() {
        // "aV" sorts before "ak" by bytes, as in the app.
        #expect(snapshot.today(on: "2026-12-21").map(\.id) == ["due", "dueToday", "a", "b", "upper", "lower"])
    }

    @Test func movesOnAtMidnightAndHidesWidgetCompletions() {
        #expect(snapshot.today(on: "2026-12-23", hiding: ["a", "due"]).map(\.id) == ["dueToday", "later", "b", "upper", "lower"])
    }

    @Test func upcomingIsSoonestFirstAndLeavesOutToday() {
        var s = snapshot
        s.todos.append(.init(id: "soon", title: "Due tomorrow", start: "2026-12-25", deadline: "2026-12-22", order: "a9"))
        s.todos.append(.init(id: "far", title: "Next month", start: "2027-01-20"))
        s.todos.append(.init(id: "undated", title: "Some time"))
        #expect(s.upcoming(after: "2026-12-21", through: "2026-12-28").map(\.id) == ["soon", "later"])
        #expect(s.upcoming(after: "2026-12-21", through: "2026-12-28", hiding: ["soon"]).map(\.id) == ["later"])
    }

    @Test func groupsByProjectWithSomedayLast() {
        let s = WidgetSnapshot(todos: [
            .init(id: "w2", title: "Work 2", projectID: "work", order: "a2"),
            .init(id: "later", title: "Some day", projectID: "work", someday: true, order: "a0"),
            .init(id: "w1", title: "Work 1", start: "2027-05-01", projectID: "work", order: "a1"),
            .init(id: "loose", title: "No project", order: "a9"),
            .init(id: "h", title: "Home", projectID: "home"),
        ], projects: [.init(id: "home", title: "Home"), .init(id: "empty", title: "Empty"), .init(id: "work", title: "Work")])
        #expect(s.groups().map(\.project?.title) == [nil, "Home", "Work"])
        #expect(s.groups().flatMap(\.todos).map(\.id) == ["loose", "h", "w1", "w2", "later"])
        #expect(s.groups(projectID: "work", hiding: ["w1"]).flatMap(\.todos).map(\.id) == ["w2", "later"])
        #expect(s.groups(projectID: "gone").isEmpty)
    }

    @Test func savesOnlyWhenContentChanges() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "snap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try snapshot.save(to: url))
        var same = snapshot
        same.generated = snapshot.generated.addingTimeInterval(60)
        #expect(try !same.save(to: url))
        var changed = snapshot
        changed.inboxCount = 3
        #expect(try changed.save(to: url))
        #expect(WidgetSnapshot.load(from: url)?.inboxCount == 3)
    }

    @Test func dayString() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 23:30 UTC on the 21st is already the 22nd in Berlin.
        let date = try Date("2026-12-21T23:30:00Z", strategy: .iso8601)
        #expect(WidgetSnapshot.dayString(date, calendar: cal) == "2026-12-22")
    }
}
