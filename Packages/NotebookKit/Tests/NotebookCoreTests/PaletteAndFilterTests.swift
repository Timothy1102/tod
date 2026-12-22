import Foundation
import Testing
@testable import NotebookCore

@Suite("Command palette matching")
struct PaletteMatchTests {
    func best(_ query: String, _ titles: [String]) -> [String] {
        titles.compactMap { t in PaletteMatch.score(query, title: t).map { (t, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    @Test func ranksStartsBeforeInsides() {
        #expect(best("plan", ["Explanation", "Launch plan", "Plan", "Planning day"]) == ["Plan", "Planning day", "Launch plan", "Explanation"])
        #expect(best("lau pl", ["Launch plan", "Plan", "Laundry"]) == ["Launch plan"])
    }

    @Test func initialsDiacriticsAndKeywords() {
        #expect(PaletteMatch.score("nt", title: "New Todo") != nil)
        #expect(PaletteMatch.score("nx", title: "New Todo") == nil)
        #expect(PaletteMatch.score("da nang", title: "Đà Nẵng trip") != nil)
        #expect(PaletteMatch.score("dark", title: "Appearance", keywords: "theme dark light") != nil)
        #expect(best("today", ["Today’s Note", "Today"]).first == "Today")
        #expect(PaletteMatch.score("  ", title: "x") == 0)
    }
}

@Suite("Saved filters")
struct SavedFilterTests {
    let today = LocalDate("2026-12-21")!

    func matches(_ f: TodoFilter, open: Bool = true, tags: [String] = [], priority: Priority = .none, project: String? = nil,
                 area: String? = nil, start: String? = nil, deadline: String? = nil) -> Bool {
        f.matches(isOpen: open, tags: tags, priority: priority, project: project, area: area,
                  start: start.flatMap(PlanDate.init), deadline: deadline.flatMap(PlanDate.init), today: today)
    }

    @Test func criteriaCombine() {
        #expect(matches(TodoFilter()))
        #expect(!matches(TodoFilter(), open: false))
        #expect(matches(TodoFilter(includesCompleted: true), open: false))
        #expect(matches(TodoFilter(tags: ["Work", "home"]), tags: ["work"]))
        #expect(!matches(TodoFilter(tags: ["Work", "home"], matchesAllTags: true), tags: ["work"]))
        let f = TodoFilter(priorities: [.high, .medium], projects: ["P"], areas: ["A"])
        #expect(matches(f, priority: .high, project: "P"))
        #expect(matches(f, priority: .medium, project: "Q", area: "A"))
        #expect(!matches(f, priority: .high, project: "Q"))
        #expect(!matches(f, priority: .low, project: "P"))
    }

    @Test func dateRanges() {
        #expect(matches(TodoFilter(dates: .overdue), deadline: "2026-12-20"))
        #expect(!matches(TodoFilter(dates: .overdue), start: "2026-12-20"))
        #expect(matches(TodoFilter(dates: .today), start: "2026-12-21T17:00"))
        #expect(matches(TodoFilter(dates: .next7Days), start: "2027-01-30", deadline: "2026-12-28"))
        #expect(!matches(TodoFilter(dates: .next7Days), deadline: "2026-12-29"))
        #expect(matches(TodoFilter(dates: .none)))
        #expect(!matches(TodoFilter(dates: .none), start: "2026-12-29"))
    }

    @Test func newTodosFitTheFilter() {
        let f = TodoFilter(tags: ["work", "calls"], matchesAllTags: true, priorities: [.medium, .high], projects: ["P"], dates: .today)
        var t = Todo(title: "x")
        f.prefill(&t, today: today)
        #expect(f.matches(isOpen: true, tags: t.tags, priority: t.priority, project: t.project, area: nil, start: t.start, deadline: t.deadline, today: today))
    }

    @Test func filesRoundTrip() throws {
        var f = SavedFilter(name: "Work soon", filter: TodoFilter(tags: ["work"], matchesAllTags: true, priorities: [.low, .high], projects: ["P"],
                                                                  areas: ["A"], dates: .next7Days, includesCompleted: true), sort: .priority)
        f.extra["colour"] = "red"
        #expect(try SavedFilter.decode(f.encoded(), fallbackID: "") == f)
        #expect(f.path.relativePath == "meta/filters/\(f.id).json")
        var s = NotebookSettings()
        s.accent = "purple"
        #expect(try NotebookSettings.decode(s.encoded(), fallbackID: "") == s)
        #expect(s.path.relativePath == "meta/settings.json")
    }
}
