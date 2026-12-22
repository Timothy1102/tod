import Foundation
import Testing
@testable import NotebookCore

private let berlin: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()

/// Monday 21 December 2026.
private let monday = LocalDate(year: 2026, month: 12, day: 21)

private func d(_ m: Int, _ day: Int, _ y: Int = 2026) -> LocalDate { LocalDate(year: y, month: m, day: day) }
private func t(_ h: Int, _ m: Int = 0) -> LocalTime { LocalTime(hour: h, minute: m) }

@Suite("Quick-add parser")
struct QuickAddTests {
    let projects = [
        QuickAddParser.Project(id: "p1", title: "Errands"),
        QuickAddParser.Project(id: "p2", title: "Home Renovation"),
        QuickAddParser.Project(id: "p3", title: "Home"),
    ]

    func parse(_ text: String, today: LocalDate = monday, ignoring: Set<String> = []) -> QuickAddResult {
        QuickAddParser(today: today, calendar: berlin, projects: projects, ignoring: ignoring).parse(text)
    }

    @Test func thePlanExample() {
        let r = parse("Call the bank tomorrow 5pm !high #finance")
        #expect(r.title == "Call the bank")
        #expect(r.start == PlanDate(d(12, 22), time: t(17)))
        #expect(r.priority == .high)
        #expect(r.tags == ["finance"])
        #expect(r.tokens.map(\.text) == ["tomorrow 5pm", "!high", "#finance"])
    }

    @Test func plainTextIsLeftAlone() {
        for text in ["Buy milk", "Work on the report", "Meet Bob at the cafe", "Pay by card", "Read chapter 5",
                     "Stand by me", "May I ask", "in a minute", "Fix #1 bug", "email bob@example.com"] {
            let r = parse(text)
            #expect(r.title == text, "\(text)")
            #expect(r.tokens.isEmpty, "\(text)")
        }
    }

    @Test(arguments: [
        ("x today", d(12, 21)), ("x tomorrow", d(12, 22)), ("x tmrw", d(12, 22)),
        ("x mon", d(12, 21)), ("x tue", d(12, 22)), ("x friday", d(12, 25)), ("x on sunday", d(12, 27)),
        ("x this fri", d(12, 25)), ("x next fri", d(1, 1, 2027)), ("x next week", d(12, 28)), ("x next monday", d(12, 28)),
        ("x weekend", d(12, 26)), ("x this weekend", d(12, 26)), ("x next month", d(1, 1, 2027)),
        ("x in 3 days", d(12, 24)), ("x in a week", d(12, 28)), ("x in 2 weeks", d(1, 4, 2027)), ("x in a month", d(1, 21, 2027)),
        ("x 24 dec", d(12, 24)), ("x dec 24", d(12, 24)), ("x December 31st", d(12, 31)), ("x 1st jan", d(1, 1, 2027)),
        ("x 21 dec", d(12, 21)), ("x 20 dec", d(12, 20, 2027)), ("x 3 mar 2028", d(3, 3, 2028)), ("x 2027-02-14", d(2, 14, 2027)),
    ])
    func startDates(text: String, expected: LocalDate) {
        let r = parse(text)
        #expect(r.title == "x")
        #expect(r.start == PlanDate(expected), "\(text)")
    }

    @Test(arguments: [
        ("x 5pm", t(17)), ("x at 5pm", t(17)), ("x 5:30pm", t(17, 30)), ("x 5 pm", t(17)), ("x 9am", t(9)),
        ("x 12am", t(0)), ("x 12pm", t(12)), ("x 17:00", t(17)), ("x at noon", t(12)), ("x 7.15am", t(7, 15)),
    ])
    func timesAloneMeanToday(text: String, expected: LocalTime) {
        let r = parse(text)
        #expect(r.title == "x")
        #expect(r.start == PlanDate(monday, time: expected), "\(text)")
    }

    @Test func aWeekdayInsideTheTitleDescribesSomething() {
        for text in ["Buy Saturday newspaper", "Read the Sunday Times today's issue", "Order sun cream", "Plan the friday meeting agenda"] {
            #expect(parse(text).title == text, "\(text)")
        }
        for (text, title) in [("Buy milk friday from Aldi", "Buy milk from Aldi"), ("Friday buy milk", "buy milk"), ("Buy milk fri", "Buy milk"),
                              ("Buy milk fri #home @Home Renovation !high", "Buy milk"), ("Send friday 5pm report", "Send report"),
                              ("Send on friday the report", "Send the report"), ("Send it friday due 2026-12-31", "Send it")] {
            let r = parse(text)
            #expect(r.title == title, "\(text)")
            #expect(r.start?.day == d(12, 25), "\(text)")
        }
    }

    @Test func atWithABareHour() {
        #expect(parse("Call Bob at 5").start == PlanDate(monday, time: t(17)))
        #expect(parse("Call Bob tomorrow at 9").start == PlanDate(d(12, 22), time: t(9)))
        #expect(parse("Call Bob at 5 tomorrow").start == PlanDate(d(12, 22), time: t(17)))
        #expect(parse("Call Bob at 14").start == PlanDate(monday, time: t(14)))
        #expect(parse("Call Bob at 5").title == "Call Bob")
        for text in ["Look at 5 houses", "Stay at 25", "Buy 5 apples", "Meet at 0"] {
            #expect(parse(text).title == text, "\(text)")
            #expect(parse(text).start == nil, "\(text)")
        }
    }

    @Test func datesWithASlash() {
        func day(_ text: String, _ locale: String) -> LocalDate? {
            QuickAddParser(today: monday, calendar: berlin, locale: Locale(identifier: locale)).parse(text).start?.day
        }
        #expect(day("x 12/1", "en_US") == d(12, 1, 2027))
        #expect(day("x 12/1", "en_GB") == d(1, 12, 2027))
        #expect(day("x 24/12", "en_US") == d(12, 24))
        #expect(day("x 24/12", "de_DE") == d(12, 24))
        #expect(day("x 12/24/27", "en_US") == d(12, 24, 2027))
        #expect(day("x 1/2/2028", "en_GB") == d(2, 1, 2028))
        #expect(day("x 31/31", "en_US") == nil)
        #expect(day("x 24/7", "en_US") == d(7, 24, 2027))
        #expect(day("x 1/2/3/4", "en_US") == nil)
        #expect(day("x and/or", "en_US") == nil)
    }

    @Test func timeAndDateInEitherOrderOrApart() {
        #expect(parse("x 5pm tomorrow").start == PlanDate(d(12, 22), time: t(17)))
        #expect(parse("x at 9am on fri").start == PlanDate(d(12, 25), time: t(9)))
        #expect(parse("x fri at 9:15").start == PlanDate(d(12, 25), time: t(9, 15)))
        let apart = parse("Dentist 3pm bring card tomorrow")
        #expect(apart.title == "Dentist bring card")
        #expect(apart.start == PlanDate(d(12, 22), time: t(15)))
    }

    @Test func deadlines() {
        let r = parse("Report due fri 5pm")
        #expect(r.title == "Report")
        #expect(r.deadline == PlanDate(d(12, 25), time: t(17)))
        #expect(r.start == nil)
        #expect(parse("Taxes by 31 dec").deadline == PlanDate(d(12, 31)))
        #expect(parse("Pay rent by 5pm").deadline == PlanDate(monday, time: t(17)))

        let both = parse("Draft tomorrow due next fri")
        #expect(both.title == "Draft")
        #expect(both.start == PlanDate(d(12, 22)))
        #expect(both.deadline == PlanDate(d(1, 1, 2027)))
    }

    @Test func onlyTheFirstDateOfEachKindIsUsed() {
        let r = parse("Move meeting from mon to tue")
        #expect(r.start == PlanDate(d(12, 21)))
        #expect(r.title == "Move meeting from to tue")
    }

    @Test func priorities() {
        #expect(parse("x !").priority == .low)
        #expect(parse("x !!").priority == .medium)
        #expect(parse("x !!!").priority == .high)
        #expect(parse("x !med").priority == .medium)
        #expect(parse("x !LOW").priority == .low)
        #expect(parse("Wow!").priority == nil)
        #expect(parse("x !nope").title == "x !nope")
    }

    @Test func tagsAndSomeday() {
        let r = parse("Plan trip #travel #Family, someday")
        #expect(r.title == "Plan trip")
        #expect(r.tags == ["travel", "Family"])
        #expect(r.someday)
    }

    @Test func projectsMatchKnownTitles() {
        #expect(parse("Buy tiles @home renovation").projectID == "p2")
        #expect(parse("Buy tiles @home-renovation").projectID == "p2")
        #expect(parse("Buy tiles @home renovation").title == "Buy tiles")
        #expect(parse("Water plants @Home").projectID == "p3")
        #expect(parse("Stamps @err").projectID == "p1")
        let unknown = parse("Ping @nobody")
        #expect(unknown.projectID == nil)
        #expect(unknown.title == "Ping @nobody")
    }

    @Test func dismissedTokensStayInTheTitle() {
        let r = parse("Buy sun cream sun", ignoring: ["sun"])
        #expect(r.title == "Buy sun cream sun")
        #expect(r.start == nil)
        // Dismissing a two-word token doesn't bring back its parts as a shorter token.
        let r2 = parse("Lunch tomorrow 1pm", ignoring: ["tomorrow 1pm"])
        #expect(r2.title == "Lunch tomorrow 1pm")
        #expect(r2.start == nil)
        let r3 = parse("Gym at 6pm", ignoring: ["at 6pm"])
        #expect(r3.start == nil)
    }

    @Test func aTextThatIsOnlyTokensIsTakenLiterally() {
        let r = parse("tomorrow")
        #expect(r.title == "tomorrow")
        #expect(r.start == nil)
        #expect(r.tokens.isEmpty)
    }

    @Test func applyFillsTheTodo() {
        var todo = Todo(title: "", start: PlanDate(monday), tags: ["x"])
        parse("Call mom fri 6pm !! #family @errands").apply(to: &todo)
        #expect(todo.title == "Call mom")
        #expect(todo.start == PlanDate(d(12, 25), time: t(18)))
        #expect(todo.priority == .medium)
        #expect(todo.tags == ["x", "family"])
        #expect(todo.project == "p1")
        #expect(todo.reminders == [.beforeStart(.zero)])

        var someday = Todo(title: "", start: PlanDate(monday))
        parse("Learn piano someday").apply(to: &someday)
        #expect(someday.someday)
        #expect(someday.start == nil)
    }
}

@Suite("Reminders")
struct ReminderTests {
    @Test func offsetsParseAndPrint() {
        let cases: [(String, ReminderOffset, String)] = [
            ("P1D", ReminderOffset(days: 1), "P1D"), ("PT1H", ReminderOffset(hours: 1), "PT1H"),
            ("PT30M", ReminderOffset(minutes: 30), "PT30M"), ("P1W", ReminderOffset(days: 7), "P1W"),
            ("PT0S", .zero, "PT0S"), ("P0D", .zero, "PT0S"), ("PT90M", ReminderOffset(minutes: 90), "PT1H30M"),
            ("p2dt3h", ReminderOffset(days: 2, hours: 3), "P2DT3H"), ("PT120S", ReminderOffset(minutes: 2), "PT2M"),
        ]
        for (text, value, canonical) in cases {
            #expect(ReminderOffset(iso: text) == value, "\(text)")
            #expect(value.iso == canonical)
            #expect(ReminderOffset(iso: canonical) == value)
        }
        for bad in ["", "P", "1D", "P1M", "P1Y", "PT", "P1H", "PTD", "P1DT", "-P1D", "P1.5D"] {
            #expect(ReminderOffset(iso: bad) == nil, "\(bad)")
        }
    }

    @Test func fireDates() {
        func instant(_ day: LocalDate, _ time: LocalTime) -> Date { PlanDate(day, time: time).instant(in: berlin) }
        let start = PlanDate(d(12, 22), time: t(17)), deadline = PlanDate(d(12, 24))
        func fire(_ r: ReminderRule) -> Date? { r.fireDate(start: start, deadline: deadline, calendar: berlin, defaultTime: t(9)) }

        #expect(fire(.at(PlanDate(d(12, 23), time: t(8)))) == instant(d(12, 23), t(8)))
        #expect(fire(.at(PlanDate(d(12, 23)))) == instant(d(12, 23), t(9)))
        #expect(fire(.beforeStart(.zero)) == instant(d(12, 22), t(17)))
        #expect(fire(.beforeStart(ReminderOffset(minutes: 15))) == instant(d(12, 22), t(16, 45)))
        // Date-only deadline: the default time, then the offset.
        #expect(fire(.beforeDeadline(ReminderOffset(days: 1))) == instant(d(12, 23), t(9)))
        #expect(ReminderRule.beforeDeadline(.zero).fireDate(start: nil, deadline: nil, calendar: berlin) == nil)
        #expect(ReminderRule.beforeDeadline("nonsense").fireDate(start: start, deadline: deadline, calendar: berlin) == nil)
    }

    @Test func dayOffsetsKeepTheWallClockAcrossDST() {
        // Berlin switches to summer time on 28 March 2027.
        let deadline = PlanDate(d(3, 29, 2027), time: t(10))
        let fire = ReminderRule.beforeDeadline(ReminderOffset(days: 1)).fireDate(start: nil, deadline: deadline, calendar: berlin)
        #expect(fire == PlanDate(d(3, 28, 2027), time: t(10)).instant(in: berlin))
    }

    @Test func plannerPicksTheSoonestFutureRemindersOfOpenTodos() {
        let now = PlanDate(monday, time: t(12)).instant(in: berlin)
        var a = Todo(id: "a", title: "A", start: PlanDate(monday, time: t(18)), reminders: [.beforeStart(.zero), .at(PlanDate(monday, time: t(8)))])
        a.deadline = PlanDate(monday, time: t(18))
        a.reminders.append(.beforeDeadline(.zero)) // same minute as the start reminder: notified once
        let b = Todo(id: "b", title: "B", reminders: [.at(PlanDate(d(12, 22), time: t(7)))])
        let done = Todo(id: "c", title: "C", status: .done, reminders: [.at(PlanDate(d(12, 22)))])
        var trashed = Todo(id: "d", title: "D", reminders: [.at(PlanDate(d(12, 22)))])
        trashed.deleted = now
        let noDate = Todo(id: "e", title: "E", reminders: [.beforeDeadline(.zero)])

        let plan = ReminderPlanner.plan([b, a, done, trashed, noDate], now: now, calendar: berlin)
        #expect(plan.map(\.todoID) == ["a", "b"])
        #expect(plan.map(\.rule) == [0, 0])
        #expect(plan[0].fireDate == PlanDate(monday, time: t(18)).instant(in: berlin))

        let many = (0..<100).map { i in Todo(id: "t\(i)", title: "", reminders: [.at(PlanDate(d(12, 22), time: t(i % 24, i / 24)))]) }
        let limited = ReminderPlanner.plan(many, now: now, calendar: berlin)
        #expect(limited.count == 64)
        #expect(limited.map(\.fireDate) == limited.map(\.fireDate).sorted())
    }

    @Test func identifiersRoundTrip() {
        let p = PlannedReminder(todoID: "7C0E4A1B-1234-4ABC-9DEF-0123456789AB", rule: 2, fireDate: Date(timeIntervalSince1970: 1_800_000_000))
        let parsed = PlannedReminder.parse(identifier: p.identifier)
        #expect(parsed?.todoID == p.todoID)
        #expect(parsed?.rule == 2)
        #expect(PlannedReminder.parse(identifier: "something.else") == nil)
    }

    @Test func snoozeReplacesPastAbsoluteReminders() {
        let now = PlanDate(monday, time: t(9, 1)).instant(in: berlin)
        var todo = Todo(title: "x", deadline: PlanDate(d(12, 24)),
                        reminders: [.at(PlanDate(monday, time: t(9))), .beforeDeadline(.zero), .at(PlanDate(d(12, 30)))])
        todo.snooze(until: now.addingTimeInterval(3600), now: now, calendar: berlin)
        #expect(todo.reminders == [.beforeDeadline(.zero), .at(PlanDate(d(12, 30))), .at(PlanDate(monday, time: t(10, 1)))])
    }

    @Test func tomorrowMovesTheStartAndRefiresAbsoluteReminders() {
        let now = PlanDate(monday, time: t(9, 5)).instant(in: berlin)
        var absolute = Todo(title: "x", start: PlanDate(monday), reminders: [.at(PlanDate(monday, time: t(9)))])
        absolute.postponeToTomorrow(firedRule: 0, now: now, calendar: berlin)
        #expect(absolute.start == PlanDate(d(12, 22)))
        #expect(absolute.reminders == [.at(PlanDate(d(12, 22), time: t(9)))])

        var relative = Todo(title: "x", start: PlanDate(monday, time: t(9)), reminders: [.beforeStart(.zero)])
        relative.postponeToTomorrow(firedRule: 0, now: now, calendar: berlin)
        #expect(relative.start == PlanDate(d(12, 22), time: t(9)))
        #expect(relative.reminders == [.beforeStart(.zero)])
    }
}

@Suite("Manual ordering")
struct ReorderTests {
    @Test func moveMatchesListOnMove() {
        let items = ["a", "b", "c", "d", "e"]
        #expect(FractionalIndex.move(items, fromOffsets: [0], toOffset: 3).items == ["b", "c", "a", "d", "e"])
        #expect(FractionalIndex.move(items, fromOffsets: [4], toOffset: 0).items == ["e", "a", "b", "c", "d"])
        let multi = FractionalIndex.move(items, fromOffsets: [1, 3], toOffset: 5)
        #expect(multi.items == ["a", "c", "e", "b", "d"])
        #expect(multi.moved == [3, 4])
    }

    @Test func movingOneItemRewritesOnlyThatItem() {
        let keys = FractionalIndex.sequence(6)
        for from in 0..<6 {
            for to in 0...6 {
                let (moved, positions) = FractionalIndex.move(keys, fromOffsets: [from], toOffset: to)
                let changes = FractionalIndex.rekey(moved, moved: positions)
                #expect(changes.count == 1)
                var result = moved
                for (i, k) in changes { result[i] = k }
                #expect(result == result.sorted())
                #expect(Set(result).count == result.count)
            }
        }
    }

    @Test func outOfOrderListsAreRepaired() {
        // Today shows overdue todos first, so the displayed keys need not be sorted; equal keys
        // happen when two devices both create a first todo.
        let lists: [[String]] = [["k", "V", "a", "c"], ["V", "V", "V"], ["z", "y", "x", "w"], ["V"], []]
        for keys in lists {
            for from in keys.indices {
                for to in 0...keys.count {
                    let (moved, positions) = FractionalIndex.move(keys, fromOffsets: [from], toOffset: to)
                    var result = moved
                    for (i, k) in FractionalIndex.rekey(moved, moved: positions) { result[i] = k }
                    #expect(zip(result, result.dropFirst()).allSatisfy { $0 < $1 }, "\(keys) \(from)→\(to): \(result)")
                }
            }
        }
    }
}
