import Foundation
import Testing
@testable import NotebookCore

private let berlin: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()

private func d(_ text: String) -> LocalDate { LocalDate(text)! }
/// Monday 21 December 2026.
private let monday = d("2026-12-21")

@Suite("Recurrence")
struct RecurrenceTests {
    func next(_ r: Recurrence, _ anchor: String, done: String? = nil) -> String {
        r.next(anchor: d(anchor), completed: d(done ?? anchor), calendar: berlin).description
    }

    @Test func daily() {
        #expect(next(Recurrence(.day), "2026-12-31") == "2027-01-01")
        #expect(next(Recurrence(.day, interval: 3), "2026-12-21") == "2026-12-24")
        // Late: missed days are skipped, and the 3-day rhythm is kept.
        #expect(next(Recurrence(.day), "2026-12-21", done: "2026-12-25") == "2026-12-26")
        #expect(next(Recurrence(.day, interval: 3), "2026-12-21", done: "2026-12-25") == "2026-12-27")
        #expect(next(Recurrence(.day, interval: 3), "2026-12-21", done: "2026-12-24") == "2026-12-27")
        // Early: after its own date, not the same one again.
        #expect(next(Recurrence(.day), "2026-12-25", done: "2026-12-21") == "2026-12-26")
        // Across the change to summer time.
        #expect(next(Recurrence(.day), "2027-03-27", done: "2027-03-28") == "2027-03-29")
    }

    @Test func weeklyOnChosenDays() {
        let r = Recurrence(.week, on: [.mon, .thu])
        #expect(next(r, "2026-12-21") == "2026-12-24")
        #expect(next(r, "2026-12-24") == "2026-12-28")
        // An occurrence moved to Tuesday doesn't move the series.
        #expect(next(r, "2026-12-22") == "2026-12-24")
        #expect(next(r, "2026-12-21", done: "2027-01-01") == "2027-01-04")
        let biweekly = Recurrence(.week, interval: 2, on: [.mon, .thu])
        #expect(next(biweekly, "2026-12-21") == "2026-12-24")
        #expect(next(biweekly, "2026-12-24") == "2027-01-04")
        #expect(next(biweekly, "2026-12-21", done: "2026-12-29") == "2027-01-04")
        // Without days: the weekday it is on.
        #expect(next(Recurrence(.week), "2026-12-23") == "2026-12-30")
        #expect(next(Recurrence(.week, on: [.sun]), "2026-12-27") == "2027-01-03")
    }

    @Test func monthlyClampsWithoutDrifting() {
        let r = Recurrence(.month, day: 31)
        #expect(next(r, "2027-01-31") == "2027-02-28")
        #expect(next(r, "2027-02-28") == "2027-03-31")
        #expect(next(r, "2026-12-31") == "2027-01-31")
        #expect(next(Recurrence(.month), "2027-01-15", done: "2027-04-20") == "2027-05-15")
        #expect(next(Recurrence(.month, interval: 3, day: 15), "2027-01-15") == "2027-04-15")
        #expect(next(Recurrence(.month, interval: 3, day: 15), "2027-01-15", done: "2027-04-15") == "2027-07-15")
        #expect(next(Recurrence(.month, interval: 3, day: 15), "2027-01-15", done: "2027-04-14") == "2027-04-15")
        // Moved past the month's end.
        #expect(next(r, "2027-02-02") == "2027-02-28")
    }

    @Test func yearly() {
        let leap = Recurrence(.year, day: 29, month: 2)
        #expect(next(leap, "2028-02-29") == "2029-02-28")
        #expect(next(leap, "2031-02-28") == "2032-02-29")
        #expect(next(Recurrence(.year), "2026-12-24") == "2027-12-24")
        #expect(next(Recurrence(.year, interval: 2), "2026-12-24") == "2028-12-24")
        #expect(next(Recurrence(.year, day: 24, month: 12), "2027-01-02") == "2027-12-24")
    }

    @Test func afterCompletion() {
        let r = Recurrence(.day, interval: 3, afterCompletion: true)
        #expect(next(r, "2026-12-01", done: "2026-12-21") == "2026-12-24")
        #expect(next(Recurrence(.month, afterCompletion: true), "2026-12-01", done: "2027-01-31") == "2027-02-28")
    }

    /// Against a slow day-by-day definition of the same rules.
    @Test func neverSkipsOrRepeatsAnOccurrence() {
        for r in [Recurrence(.day, interval: 4), Recurrence(.week, interval: 3, on: [.tue, .sat]), Recurrence(.month, interval: 2, day: 30)] {
            var seen = [d("2026-12-30")]
            for _ in 0..<20 { seen.append(r.next(anchor: seen.last!, completed: seen.last!, calendar: berlin)) }
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 < $1 })
            // Completed on any day in between, the answer is the next one in the list (daily and weekly keep their phase).
            guard r.unit != .month else { continue }
            for (a, b) in zip(seen.dropFirst(), seen.dropFirst(2)) {
                var day = a
                while day < b {
                    #expect(r.next(anchor: seen[1], completed: day, calendar: berlin) == b)
                    day = day.adding(days: 1, calendar: berlin)
                }
            }
        }
    }

    @Test func roundTripsThroughFiles() throws {
        let rules = [
            Recurrence(.day), Recurrence(.day, interval: 3, afterCompletion: true), Recurrence(.week, on: [.mon, .thu]),
            Recurrence(.week, interval: 2, on: [.sun]), Recurrence(.month, day: 31), Recurrence(.year, day: 24, month: 12),
        ]
        for rule in rules {
            var t = Todo(title: "x", start: PlanDate(monday))
            t.recurrence = rule.value
            #expect(try Todo.decode(t.encoded(), fallbackID: t.id).repeats == rule)
        }
        #expect(Recurrence(.map(["every": "week", "on": .array(["Monday", "thu"])])) == Recurrence(.week, on: [.mon, .thu]))
        #expect(Recurrence("weekly") == Recurrence(.week))
        #expect(Recurrence(.map(["every": "fortnight"])) == nil)
        #expect(Recurrence(.null) == nil)
    }

    @Test func unreadableRulesAreKeptInTheFile() throws {
        var t = Todo(title: "x")
        t.recurrence = .map(["every": "full-moon"])
        let back = try Todo.decode(t.encoded(), fallbackID: t.id)
        #expect(back.repeats == nil)
        #expect(back.recurrence == t.recurrence)
        #expect(back.nextOccurrence() == nil)
    }

    @Test func settingARuleGivesADatelessTodoItsFirstDate() {
        var t = Todo(title: "Bins", someday: true)
        t.setRepeat(Recurrence(.week, on: [.wed]), today: monday, calendar: berlin)
        #expect(t.start == PlanDate("2026-12-23"))
        #expect(!t.someday)
        var u = Todo(title: "Rent", deadline: PlanDate("2027-01-31"))
        u.setRepeat(Recurrence(.month), today: monday, calendar: berlin)
        #expect(u.start == nil)
        #expect(u.repeats?.day == 31)
        u.setRepeat(nil)
        #expect(u.recurrence.isNull)
    }

    @Test func nextOccurrenceMovesDatesAndReminders() throws {
        let now = PlanDate("2026-12-21T18:00")!.instant(in: berlin)
        var t = Todo(title: "Report", status: .done, priority: .high, start: PlanDate("2026-12-21T09:30"), deadline: PlanDate("2026-12-23"),
                     project: "P", tags: ["work"], reminders: [.at(PlanDate("2026-12-20T20:00")!)], body: "notes\n", now: now)
        t.recurrence = Recurrence(.week, on: [.mon]).value
        t.source = TodoSource(note: "N", block: "t-1")
        let n = try #require(t.nextOccurrence(completedOn: monday, now: now, calendar: berlin))
        #expect(n.id == Todo.nextOccurrenceID(after: t.id))
        #expect(UUID(uuidString: n.id) != nil)
        #expect(n.status == .todo && n.completed == nil)
        #expect(n.start == PlanDate("2026-12-28T09:30"))
        #expect(n.deadline == PlanDate("2026-12-30"))
        #expect(n.reminders == [.at(PlanDate("2026-12-27T20:00")!)])
        #expect(n.priority == .high && n.project == "P" && n.tags == ["work"] && n.body == "notes\n")
        #expect(n.source == TodoSource(note: "N"))
        // With a relative reminder, a fixed one that fired came from Snooze.
        t.reminders.append(.beforeStart(.zero))
        #expect(try #require(t.nextOccurrence(completedOn: monday, now: now, calendar: berlin)).reminders == [.beforeStart(.zero)])
    }

    @Test func sameRecordMadeOnTwoDevicesIsNotAConflict() {
        var t = Todo(title: "Daily", status: .done, start: PlanDate(monday))
        t.recurrence = Recurrence(.day).value
        let a = t.nextOccurrence(completedOn: monday, now: Date(timeIntervalSince1970: 1_000), calendar: berlin)!
        let b = t.nextOccurrence(completedOn: monday, now: Date(timeIntervalSince1970: 2_000), calendar: berlin)!
        #expect(a.id == b.id)
        let m = RecordMerge.merge(base: nil, local: a.file, remote: b.file, kind: .todo)
        #expect(!m.hadConflict && m.loser == nil && m.merged == b.file)
        var c = b
        c.title = "Changed"
        #expect(RecordMerge.merge(base: nil, local: a.file, remote: c.file, kind: .todo).hadConflict)
    }
}

@Suite("Quick-add: repeating")
struct QuickAddRecurrenceTests {
    func parse(_ text: String, ignoring: Set<String> = []) -> QuickAddResult {
        QuickAddParser(today: monday, calendar: berlin, ignoring: ignoring).parse(text)
    }

    @Test(arguments: [
        ("x every day", Recurrence(.day), "2026-12-21"),
        ("x every other day", Recurrence(.day, interval: 2), "2026-12-21"),
        ("x every 2 weeks", Recurrence(.week, interval: 2), "2026-12-21"),
        ("x every wed", Recurrence(.week, on: [.wed]), "2026-12-23"),
        ("x every mon and thu", Recurrence(.week, on: [.mon, .thu]), "2026-12-21"),
        ("x every tue, thu, sat", Recurrence(.week, on: [.tue, .thu, .sat]), "2026-12-22"),
        ("x every weekday", Recurrence(.week, on: Weekday.weekdays), "2026-12-21"),
        ("x every 2 weeks on fri", Recurrence(.week, interval: 2, on: [.fri]), "2026-12-25"),
        ("x every 15th", Recurrence(.month, day: 15), "2027-01-15"),
        ("x every month on the 31st", Recurrence(.month, day: 31), "2026-12-31"),
        ("x every 24 dec", Recurrence(.year, day: 24, month: 12), "2026-12-24"),
        ("x every 3 days after completion", Recurrence(.day, interval: 3, afterCompletion: true), "2026-12-21"),
        ("x every! 2 weeks", Recurrence(.week, interval: 2, afterCompletion: true), "2026-12-21"),
    ])
    func rules(text: String, rule: Recurrence, start: String) {
        let r = parse(text)
        #expect(r.title == "x")
        #expect(r.recurrence == rule)
        #expect(r.start?.description == start)
    }

    @Test func timesAndDatesCombine() {
        let r = parse("Standup every weekday 9:30 #work")
        #expect(r.title == "Standup")
        #expect(r.start == PlanDate("2026-12-21T09:30"))
        var t = Todo()
        r.apply(to: &t)
        #expect(t.repeats == Recurrence(.week, on: Weekday.weekdays))
        #expect(t.reminders == [.beforeStart(.zero)])

        let rent = parse("Rent every month due 1 jan")
        #expect(rent.start == nil && rent.deadline == PlanDate("2027-01-01"))
        var u = Todo()
        rent.apply(to: &u)
        #expect(u.repeats == Recurrence(.month, day: 1))
        #expect(parse("Water plants every week tomorrow").start == PlanDate("2026-12-22"))
    }

    @Test func ordinaryWordsStay() {
        for text in ["Thank every one", "Write weekly report", "every", "Read every 15 pages", "Check every box"] {
            #expect(parse(text).title == text, "\(text)")
            #expect(parse(text).recurrence == nil, "\(text)")
        }
        #expect(parse("Buy every day carry", ignoring: ["every day"]).title == "Buy every day carry")
    }
}
