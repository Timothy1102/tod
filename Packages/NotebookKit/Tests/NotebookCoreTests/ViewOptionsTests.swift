import Foundation
import Testing
@testable import NotebookCore

@Suite("View options and the calendar grid")
struct ViewOptionsTests {
    func calendar(firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        c.firstWeekday = firstWeekday
        return c
    }

    // MARK: Options

    @Test func optionsSurviveTheRoundTrip() throws {
        var o = TodoViewOptions(layout: .board)
        o.listGrouping = .date
        o.boardGrouping = .priority
        o.sort = .created
        o.reversed = true
        o.showsCompleted = false
        o.dates = .next7Days
        o.priorities = [.high, .low]
        o.tags = ["home"]
        o.span = .week
        o.showsUndated = false
        o.collapsedSections = ["", "work"]
        #expect(try JSONDecoder().decode(TodoViewOptions.self, from: JSONEncoder().encode(o)) == o)
    }

    @Test func unknownStoredValuesFallBack() throws {
        let json = #"{"layout":"gantt","sort":"colour","priorities":["high","urgent"],"reversed":"yes","dates":3,"span":"week"}"#
        let o = try JSONDecoder().decode(TodoViewOptions.self, from: Data(json.utf8))
        #expect(o.layout == .list)
        #expect(o.sort == nil)
        #expect(o.priorities == [.high])
        #expect(!o.reversed)
        #expect(o.dates == .any)
        #expect(o.span == .week)
        #expect(o.showsUndated == nil)
        #expect(try JSONDecoder().decode(TodoViewOptions.self, from: Data("{}".utf8)) == TodoViewOptions())
    }

    @Test func resetKeepsTheLayout() {
        var o = TodoViewOptions(layout: .calendar)
        o.span = .week
        #expect(!o.isCustomized)
        o.sort = .title
        o.tags = ["a"]
        #expect(o.isCustomized && o.isFiltering)
        o.collapsedSections = ["work"]
        o.reset()
        #expect(o.layout == .calendar && o.span == .week && !o.isCustomized)
        // Folded sections are not a filter or a sort.
        #expect(o.collapsedSections == ["work"])
    }

    // MARK: Groups

    @Test func groupsChangeTheirField() {
        var t = Todo(title: "A")
        TodoGroupKey.status(.inProgress).apply(to: &t)
        #expect(t.status == .inProgress)
        TodoGroupKey.priority(.high).apply(to: &t)
        TodoGroupKey.project("p").apply(to: &t)
        #expect(t.priority == .high && t.project == "p")
        TodoGroupKey.project(nil).apply(to: &t)
        #expect(t.project == nil)
        TodoGroupKey.status(.done).apply(to: &t)
        #expect(t.completed != nil)
        let done = t
        TodoGroupKey.status(.done).apply(to: &t)
        #expect(t == done)
        TodoGroupKey.status(.todo).apply(to: &t)
        #expect(t.completed == nil)
    }

    @Test func dateRanges() {
        let today = LocalDate(year: 2026, month: 12, day: 22)
        func range(_ start: Int?, _ deadline: Int? = nil) -> TodoGroupKey.DateRange {
            TodoGroupKey.range(start: start.map { PlanDate(today.adding(days: $0)) },
                               deadline: deadline.map { PlanDate(today.adding(days: $0)) }, today: today)
        }
        #expect(range(nil) == .none)
        #expect(range(-3) == .today)
        #expect(range(nil, -1) == .overdue)
        #expect(range(5, -1) == .overdue)
        #expect(range(0, 4) == .today)
        #expect(range(1) == .tomorrow)
        #expect(range(9, 7) == .next7Days)
        #expect(range(8) == .later)
    }

    // MARK: Grid

    @Test func monthsHaveWholeWeeks() {
        // February 2027 starts on a Monday and has 28 days.
        #expect(CalendarMonth(year: 2027, month: 2).weeks(calendar: calendar(firstWeekday: 2)).count == 4)
        #expect(CalendarMonth(year: 2027, month: 2).weeks(calendar: calendar(firstWeekday: 1)).count == 5)
        // August 2026 starts on a Saturday.
        #expect(CalendarMonth(year: 2026, month: 8).weeks(calendar: calendar(firstWeekday: 2)).count == 6)

        for first in [1, 2, 7] {
            let c = calendar(firstWeekday: first)
            var month = CalendarMonth(year: 2025, month: 11)
            for _ in 0..<30 {
                let weeks = month.weeks(calendar: c), days = weeks.flatMap { $0 }
                #expect(weeks.allSatisfy { $0.count == 7 && $0.contains(where: month.contains) })
                #expect(Set(days).count == days.count && days == days.sorted())
                #expect(days.filter(month.contains).count == c.range(of: .day, in: .month, for: month.firstDay.startOfDay(in: c))!.count)
                #expect(c.component(.weekday, from: days[0].startOfDay(in: c)) == first)
                month = month.adding(months: 1)
            }
        }
    }

    @Test func monthsAdd() {
        let december = CalendarMonth(year: 2026, month: 12)
        #expect(december.adding(months: 1) == CalendarMonth(year: 2027, month: 1))
        #expect(december.adding(months: -12) == CalendarMonth(year: 2025, month: 12))
        #expect(CalendarMonth(year: 2026, month: 1).adding(months: -1) == CalendarMonth(year: 2025, month: 12))
        #expect(december.adding(months: 0) == december && december < december.adding(months: 1))
    }

    @Test func weekOfADay() {
        let tuesday = LocalDate(year: 2026, month: 12, day: 22)
        #expect(tuesday.week(calendar: calendar(firstWeekday: 2)).first == LocalDate(year: 2026, month: 12, day: 21))
        #expect(tuesday.week(calendar: calendar(firstWeekday: 1)).first == LocalDate(year: 2026, month: 12, day: 20))
        #expect(tuesday.week(calendar: calendar(firstWeekday: 3)).first == tuesday)
        // Over the change to summer time.
        let march = LocalDate(year: 2026, month: 3, day: 29).week(calendar: calendar(firstWeekday: 2))
        #expect(Set(march).count == 7 && march.last == LocalDate(year: 2026, month: 3, day: 29))
    }
}
