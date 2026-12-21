import Foundation

/// A non-negative ISO 8601 duration as used by relative reminders: `P1D`, `PT1H`, `PT30M`, `P1W`, `PT0S`.
/// Days are calendar days (DST-safe); hours and minutes are elapsed time.
public struct ReminderOffset: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var days: Int
    public var minutes: Int

    public init(days: Int = 0, hours: Int = 0, minutes: Int = 0) {
        self.days = days
        self.minutes = hours * 60 + minutes
    }

    public static let zero = ReminderOffset()

    /// Parses `P[nW][nD][T[nH][nM][nS]]`. Seconds are rounded down to minutes. Years and months are refused.
    public init?(iso text: String) {
        var s = Substring(text.trimmingCharacters(in: .whitespaces).uppercased())
        guard s.first == "P" else { return nil }
        s.removeFirst()
        var days = 0, minutes = 0, seconds = 0
        var inTime = false
        var number = ""
        var sawComponent = false, sawTimeComponent = false
        for c in s {
            if c == "T" {
                guard !inTime, number.isEmpty else { return nil }
                inTime = true
            } else if c.isASCII, c.isNumber {
                number.append(c)
            } else {
                guard let n = Int(number) else { return nil }
                number = ""
                sawComponent = true
                sawTimeComponent = sawTimeComponent || inTime
                switch (inTime, c) {
                case (false, "W"): days += n * 7
                case (false, "D"): days += n
                case (true, "H"): minutes += n * 60
                case (true, "M"): minutes += n
                case (true, "S"): seconds += n
                default: return nil
                }
            }
        }
        guard number.isEmpty, sawComponent, !inTime || sawTimeComponent else { return nil }
        self.days = days
        self.minutes = minutes + seconds / 60
    }

    /// Canonical form: `P1D`, `PT1H30M`, `P2DT3H`, `PT0S`.
    public var iso: String {
        if days == 0 && minutes == 0 { return "PT0S" }
        var out = "P"
        if days > 0 { out += days % 7 == 0 && minutes == 0 ? "\(days / 7)W" : "\(days)D" }
        if minutes > 0 {
            out += "T"
            if minutes >= 60 { out += "\(minutes / 60)H" }
            if minutes % 60 > 0 { out += "\(minutes % 60)M" }
        }
        return out
    }

    public var description: String { iso }

    public static func < (a: ReminderOffset, b: ReminderOffset) -> Bool {
        (a.days, a.minutes) < (b.days, b.minutes)
    }

    /// `date` moved back by this offset.
    public func before(_ date: Date, calendar: Calendar = .current) -> Date {
        let d = days == 0 ? date : calendar.date(byAdding: .day, value: -days, to: date) ?? date
        return d.addingTimeInterval(TimeInterval(-minutes * 60))
    }
}

extension ReminderRule {
    /// The instant this reminder fires, or nil when it is relative to a date the todo doesn't have
    /// (or its duration is unreadable). Date-only values use `defaultTime`.
    public func fireDate(start: PlanDate?, deadline: PlanDate?, calendar: Calendar = .current,
                         defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) -> Date? {
        switch self {
        case .at(let d):
            return d.instant(in: calendar, defaultTime: defaultTime)
        case .beforeDeadline(let text):
            guard let deadline, let offset = ReminderOffset(iso: text) else { return nil }
            return offset.before(deadline.instant(in: calendar, defaultTime: defaultTime), calendar: calendar)
        case .beforeStart(let text):
            guard let start, let offset = ReminderOffset(iso: text) else { return nil }
            return offset.before(start.instant(in: calendar, defaultTime: defaultTime), calendar: calendar)
        }
    }

    /// Relative to the start date or deadline (it moves when that date moves).
    public var isRelative: Bool {
        if case .at = self { return false }
        return true
    }

    public static func beforeDeadline(_ offset: ReminderOffset) -> ReminderRule { .beforeDeadline(offset.iso) }
    public static func beforeStart(_ offset: ReminderOffset) -> ReminderRule { .beforeStart(offset.iso) }
}

extension Todo {
    /// When each reminder fires, in rule order (nil for one that can't fire).
    public func reminderDates(calendar: Calendar = .current, defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) -> [Date?] {
        reminders.map { $0.fireDate(start: start, deadline: deadline, calendar: calendar, defaultTime: defaultTime) }
    }

    /// "Snooze": an absolute reminder at `until`. Absolute reminders that have already fired are dropped,
    /// so snoozing repeatedly doesn't pile up old entries in the file.
    public mutating func snooze(until: Date, now: Date = .now, calendar: Calendar = .current,
                                defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) {
        reminders.removeAll { rule in
            guard case .at = rule, let d = rule.fireDate(start: start, deadline: deadline, calendar: calendar, defaultTime: defaultTime) else { return false }
            return d <= now
        }
        let c = calendar.dateComponents([.hour, .minute], from: until)
        let at = ReminderRule.at(PlanDate(LocalDate(until, calendar: calendar), time: LocalTime(hour: c.hour!, minute: c.minute!)))
        if !reminders.contains(at) { reminders.append(at) }
    }

    /// "Tomorrow" from a reminder: starts tomorrow (keeping its time of day), and the reminder fires
    /// again tomorrow at the same time. A reminder relative to the start date moves with it by itself.
    public mutating func postponeToTomorrow(firedRule index: Int?, now: Date = .now, calendar: Calendar = .current,
                                            defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) {
        let tomorrow = LocalDate.today(calendar: calendar, now: now).adding(days: 1, calendar: calendar)
        let fired = index.flatMap { reminders.indices.contains($0) ? reminders[$0] : nil }
        let firedAt = fired?.fireDate(start: start, deadline: deadline, calendar: calendar, defaultTime: defaultTime)
        start = PlanDate(tomorrow, time: start?.time)
        someday = false
        if let fired, case .beforeStart = fired { return }
        if let firedAt {
            // Tomorrow at the time of day it fired today.
            let c = calendar.dateComponents([.hour, .minute], from: firedAt)
            let again = PlanDate(tomorrow, time: LocalTime(hour: c.hour!, minute: c.minute!))
            snooze(until: again.instant(in: calendar), now: now, calendar: calendar, defaultTime: defaultTime)
        }
    }
}

/// One local notification to schedule.
public struct PlannedReminder: Sendable, Hashable {
    public var todoID: String
    /// Index into the todo's `reminders`.
    public var rule: Int
    public var fireDate: Date

    /// Stable for the same todo, rule and moment, so rescheduling is a cheap diff.
    public var identifier: String {
        "todo.\(todoID).\(rule).\(Int(fireDate.timeIntervalSince1970))"
    }

    /// Parses `identifier` back (for notification actions).
    public static func parse(identifier: String) -> (todoID: String, rule: Int)? {
        let parts = identifier.split(separator: ".")
        guard parts.count == 4, parts[0] == "todo", let rule = Int(parts[2]) else { return nil }
        return (String(parts[1]), rule)
    }
}

public enum ReminderPlanner {
    /// iOS keeps at most 64 pending local notifications per app.
    public static let limit = 64

    /// The soonest future reminders of open, live todos, at most `limit`, sorted by time.
    /// Two rules of one todo that fire at the same minute notify once.
    public static func plan(_ todos: [Todo], now: Date = .now, calendar: Calendar = .current,
                            defaultTime: LocalTime = LocalTime(hour: 9, minute: 0), limit: Int = limit) -> [PlannedReminder] {
        var out: [PlannedReminder] = []
        for todo in todos where todo.status.isOpen && !todo.isDeleted {
            var seen = Set<Date>()
            for (i, date) in todo.reminderDates(calendar: calendar, defaultTime: defaultTime).enumerated() {
                guard let date, date > now, seen.insert(date).inserted else { continue }
                out.append(PlannedReminder(todoID: todo.id, rule: i, fireDate: date))
            }
        }
        out.sort { ($0.fireDate, $0.todoID, $0.rule) < ($1.fireDate, $1.todoID, $1.rule) }
        return Array(out.prefix(limit))
    }
}
