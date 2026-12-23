import Foundation

/// A month of a year, for the calendar.
public struct CalendarMonth: Hashable, Comparable, Sendable {
    public var year: Int
    /// 1…12
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(_ day: LocalDate) {
        self.init(year: day.year, month: day.month)
    }

    public static func < (a: CalendarMonth, b: CalendarMonth) -> Bool { (a.year, a.month) < (b.year, b.month) }

    public var firstDay: LocalDate { LocalDate(year: year, month: month, day: 1) }

    public func adding(months n: Int) -> CalendarMonth {
        let index = year * 12 + month - 1 + n
        return CalendarMonth(year: index / 12, month: index % 12 + 1)
    }

    public func contains(_ day: LocalDate) -> Bool { day.year == year && day.month == month }

    /// The whole weeks that cover the month (4 to 6 of them), starting on the calendar's first weekday.
    public func weeks(calendar: Calendar = .current) -> [[LocalDate]] {
        var out: [[LocalDate]] = []
        var week = firstDay.week(calendar: calendar)
        repeat {
            out.append(week)
            week = week[6].adding(days: 1, calendar: calendar).week(calendar: calendar)
        } while contains(week[0])
        return out
    }
}

extension LocalDate {
    /// The seven days of the week this day is in, starting on the calendar's first weekday.
    public func week(calendar: Calendar = .current) -> [LocalDate] {
        let weekday = calendar.component(.weekday, from: startOfDay(in: calendar))
        let first = adding(days: -((weekday - calendar.firstWeekday + 7) % 7), calendar: calendar)
        return (0..<7).map { first.adding(days: $0, calendar: calendar) }
    }
}
