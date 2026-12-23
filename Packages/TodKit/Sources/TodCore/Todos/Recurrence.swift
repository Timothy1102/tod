import CryptoKit
import Foundation

/// A day of the week, written `mon` … `sun` in files.
public enum Weekday: String, Sendable, Hashable, CaseIterable, Codable, Comparable {
    case mon, tue, wed, thu, fri, sat, sun

    /// Days after Monday (0…6).
    public var index: Int { Weekday.allCases.firstIndex(of: self)! }
    public static func < (a: Weekday, b: Weekday) -> Bool { a.index < b.index }

    /// `Calendar` weekday number (1 = Sunday).
    public var calendarNumber: Int { index == 6 ? 1 : index + 2 }

    public init(calendarNumber n: Int) { self = Weekday.allCases[(n + 5) % 7] }

    public init(_ day: LocalDate, calendar: Calendar = .current) {
        self.init(calendarNumber: calendar.component(.weekday, from: day.startOfDay(in: calendar)))
    }

    /// Tolerant: `mon`, `Monday`, `MON`.
    public init?(loose text: String) {
        let key = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard key.count >= 3, let day = Weekday(rawValue: String(key.prefix(3))) else { return nil }
        self = day
    }

    public static let weekdays: Set<Weekday> = [.mon, .tue, .wed, .thu, .fri]
}

/// How a todo repeats (`recurrence:` in its front matter).
///
/// ```yaml
/// recurrence: { every: week, on: [mon, thu] }
/// recurrence: { every: month, interval: 2, day: 31 }      # the 31st, or the last day of a shorter month
/// recurrence: { every: year, month: 12, day: 24 }
/// recurrence: { every: day, interval: 3, after: completion }
/// ```
///
/// The days belong to the rule, not to the todo's date, so moving one occurrence ("Tomorrow") does not
/// move the ones after it. A hand-written rule without them follows the todo's own date.
public struct Recurrence: Sendable, Hashable {
    public enum Unit: String, Sendable, Hashable, CaseIterable {
        case day, week, month, year
    }

    public var unit: Unit
    /// Every `interval` units (at least 1).
    public var interval: Int
    /// Weekly: the days it falls on.
    public var weekdays: Set<Weekday>
    /// Monthly and yearly: the day of the month (1…31), or the month's last day if it is shorter.
    public var day: Int?
    /// Yearly: the month (1…12).
    public var month: Int?
    /// Counted from the day it is completed, instead of from its date.
    public var afterCompletion: Bool

    public init(_ unit: Unit, interval: Int = 1, on weekdays: Set<Weekday> = [], day: Int? = nil, month: Int? = nil,
                afterCompletion: Bool = false) {
        self.unit = unit
        self.interval = min(max(interval, 1), 999)
        self.weekdays = weekdays
        self.day = day
        self.month = month
        self.afterCompletion = afterCompletion
    }

    // MARK: Files

    /// Nil when there is no rule or it can't be understood (the raw value is kept in the file either way).
    public init?(_ value: FMValue) {
        // Tolerate `recurrence: weekly` and `recurrence: week`.
        if let s = value.stringValue {
            guard let unit = Self.unit(s) else { return nil }
            self.init(unit)
            return
        }
        guard let m = value.mapValue, let unit = m["every"]?.scalarText.flatMap(Self.unit) else { return nil }
        let r = FieldReader(fm: m)
        let interval = m["interval"]?.intValue ?? 1
        guard interval >= 1 else { return nil }
        self.init(
            unit, interval: interval,
            on: unit == .week ? Set(r.stringArray("on").compactMap(Weekday.init(loose:))) : [],
            day: unit == .month || unit == .year ? m["day"]?.intValue.flatMap { (1...31).contains($0) ? $0 : nil } : nil,
            month: unit == .year ? m["month"]?.intValue.flatMap { (1...12).contains($0) ? $0 : nil } : nil,
            afterCompletion: r.string("after")?.lowercased() == "completion"
        )
    }

    private static func unit(_ text: String) -> Unit? {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "day", "days", "daily": .day
        case "week", "weeks", "weekly": .week
        case "month", "months", "monthly": .month
        case "year", "years", "yearly", "annually": .year
        default: nil
        }
    }

    public var value: FMValue {
        var m: FMMap = ["every": .string(unit.rawValue)]
        if interval > 1 { m["interval"] = .int(interval) }
        if afterCompletion {
            m["after"] = "completion"
            return .map(m)
        }
        if unit == .week, !weekdays.isEmpty { m["on"] = .array(weekdays.sorted().map { .string($0.rawValue) }) }
        if unit == .year, let month { m["month"] = .int(month) }
        if unit == .month || unit == .year, let day { m["day"] = .int(day) }
        return .map(m)
    }

    // MARK: Dates

    /// The rule with its days filled in from `date` where it names none, so later moves of one
    /// occurrence don't shift the series.
    public func anchored(to date: LocalDate, calendar: Calendar = .current) -> Recurrence {
        guard !afterCompletion else { return self }
        var r = self
        switch unit {
        case .day: break
        case .week: if r.weekdays.isEmpty { r.weekdays = [Weekday(date, calendar: calendar)] }
        case .month: if r.day == nil { r.day = date.day }
        case .year:
            if r.month == nil { r.month = date.month; r.day = r.day ?? date.day }
            if r.day == nil { r.day = date.day }
        }
        return r
    }

    /// The first day on or after `day` the rule allows.
    public func first(onOrAfter day: LocalDate, calendar: Calendar = .current) -> LocalDate {
        guard !afterCompletion, unit != .day else { return day }
        // With interval 1 the phase doesn't matter: the first match is the first occurrence.
        var every = self
        every.interval = 1
        let rule = every.anchored(to: day, calendar: calendar)
        return rule.next(anchor: day.adding(days: -1, calendar: calendar), completed: day.adding(days: -1, calendar: calendar), calendar: calendar)
    }

    /// The day after `anchor` (the todo's date) on which it is due again, given the day it was completed.
    /// Occurrences that already passed are skipped: a daily todo completed four days late is next due tomorrow.
    public func next(anchor: LocalDate, completed: LocalDate, calendar: Calendar = .current) -> LocalDate {
        if afterCompletion { return step(completed, 1, calendar) }
        let rule = anchored(to: anchor, calendar: calendar)
        let after = max(anchor, completed)
        switch rule.unit {
        case .day:
            let gap = days(from: anchor, to: after, calendar)
            return anchor.adding(days: (gap / interval + 1) * interval, calendar: calendar)
        case .week:
            let monday = anchor.adding(days: -Weekday(anchor, calendar: calendar).index, calendar: calendar)
            var week = days(from: monday, to: after, calendar) / 7 / interval * interval
            while true {
                for d in rule.weekdays.sorted() {
                    let date = monday.adding(days: week * 7 + d.index, calendar: calendar)
                    if date > after { return date }
                }
                week += interval
            }
        case .month, .year:
            let months = rule.unit == .year ? interval * 12 : interval
            let month = rule.unit == .year ? rule.month ?? anchor.month : anchor.month
            let start = anchor.year * 12 + month - 1
            let gap = after.year * 12 + after.month - 1 - start
            // The anchor's own month (or year) counts only when every one does: with a longer interval
            // it already had its turn.
            var k = max(gap / months - 1, interval == 1 ? 0 : 1)
            while true {
                let date = Self.date(monthIndex: start + k * months, day: rule.day ?? anchor.day, calendar)
                if date > after { return date }
                k += 1
            }
        }
    }

    private func step(_ day: LocalDate, _ n: Int, _ calendar: Calendar) -> LocalDate {
        let component: Calendar.Component = switch unit {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        return LocalDate(calendar.date(byAdding: component, value: n * interval, to: day.startOfDay(in: calendar))!, calendar: calendar)
    }

    private func days(from a: LocalDate, to b: LocalDate, _ calendar: Calendar) -> Int {
        a.days(until: b, calendar: calendar)
    }

    private static func date(monthIndex: Int, day: Int, _ calendar: Calendar) -> LocalDate {
        let first = LocalDate(year: monthIndex / 12, month: monthIndex % 12 + 1, day: 1)
        let length = calendar.range(of: .day, in: .month, for: first.startOfDay(in: calendar))!.count
        return LocalDate(year: first.year, month: first.month, day: min(day, length))
    }
}

extension LocalDate {
    /// Calendar days from this day to `other` (negative if it is earlier).
    public func days(until other: LocalDate, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: startOfDay(in: calendar), to: other.startOfDay(in: calendar)).day!
    }
}

extension Todo {
    /// The repeat rule, if there is one this version understands.
    public var repeats: Recurrence? { Recurrence(recurrence) }

    /// Sets the repeat rule. A todo with no date gets its first one, since a series has to start somewhere.
    public mutating func setRepeat(_ rule: Recurrence?, today: LocalDate = .today(), calendar: Calendar = .current) {
        guard let rule else {
            recurrence = .null
            return
        }
        someday = false
        if start == nil && deadline == nil {
            start = PlanDate(rule.first(onOrAfter: today, calendar: calendar))
        }
        recurrence = rule.anchored(to: (start ?? deadline)!.day, calendar: calendar).value
    }

    /// The ID of the todo that follows a completed occurrence.
    ///
    /// Derived from the completed one, so two devices that both complete it before syncing make the
    /// same record instead of two. That is also why the text below keeps the app's former name: with another one,
    /// the occurrences there are would no longer be found.
    public static func nextOccurrenceID(after id: String) -> String {
        var bytes = Array(SHA256.hash(data: Data("notebook.next-occurrence:\(id)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80 // UUID version 8 (custom)
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)).uuidString }
    }

    /// The next occurrence of a repeating todo completed (or cancelled) on `completedOn`: a new open todo with
    /// its dates moved on. Nil if it doesn't repeat.
    ///
    /// The deadline and fixed reminders keep their distance to the start date. If the todo also has a reminder
    /// relative to its dates, fixed ones that already fired are dropped: they come from Snooze.
    public func nextOccurrence(completedOn: LocalDate = .today(), now: Date = .now, calendar: Calendar = .current,
                               defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) -> Todo? {
        guard let rule = repeats else { return nil }
        let anchor = (start ?? deadline)?.day ?? completedOn
        let next = rule.next(anchor: anchor, completed: completedOn, calendar: calendar)
        let shift = anchor.days(until: next, calendar: calendar)
        func moved(_ d: PlanDate) -> PlanDate { PlanDate(d.day.adding(days: shift, calendar: calendar), time: d.time) }

        var t = self
        t.id = Self.nextOccurrenceID(after: id)
        t.created = Timestamp.truncated(now)
        t.updated = t.created
        t.setStatus(.todo)
        t.deleted = nil
        t.comments = [] // They are about the occurrence they were written on.
        t.someday = false
        t.start = start.map(moved)
        t.deadline = deadline.map(moved)
        if start == nil && deadline == nil { t.start = PlanDate(next) }
        t.recurrence = rule.anchored(to: anchor, calendar: calendar).value
        let hasRelative = reminders.contains(where: \.isRelative)
        t.reminders = reminders.compactMap { rule in
            guard case .at(let d) = rule else { return rule }
            if hasRelative, d.instant(in: calendar, defaultTime: defaultTime) <= now { return nil }
            return .at(moved(d))
        }
        // The checklist line stays with the occurrence it was made for; the note is still its origin.
        if let source { t.source = TodoSource(note: source.note) }
        return t
    }

    /// A subtask copied, unchecked, to the next occurrence of its parent.
    func copied(toParent parent: String, now: Date) -> Todo {
        var t = self
        t.id = Self.nextOccurrenceID(after: id)
        t.parent = parent
        t.created = Timestamp.truncated(now)
        t.updated = t.created
        t.setStatus(.todo)
        t.deleted = nil
        t.comments = []
        return t
    }

    /// The next occurrence's subtasks.
    public static func nextSubtasks(_ subtasks: [Todo], parent: String, now: Date = .now) -> [Todo] {
        subtasks.map { $0.copied(toParent: parent, now: now) }
    }
}
