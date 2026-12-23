import Foundation

/// A calendar day with no time zone (`2026-12-21`).
///
/// "Due 21 December" must stay 21 December when you travel, so date-only
/// values are never stored as instants.
public struct LocalDate: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses `YYYY-MM-DD`.
    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// The day `date` falls on in `calendar`'s time zone.
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (a: LocalDate, b: LocalDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Midnight at the start of this day in `calendar`'s time zone.
    public func startOfDay(in calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    public func adding(days: Int, calendar: Calendar = .current) -> LocalDate {
        LocalDate(calendar.date(byAdding: .day, value: days, to: startOfDay(in: calendar))!, calendar: calendar)
    }

    public static func today(calendar: Calendar = .current, now: Date = .now) -> LocalDate {
        LocalDate(now, calendar: calendar)
    }
}

/// A wall-clock time of day (`17:00`).
public struct LocalTime: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    /// Parses `HH:MM` or `HH:MM:SS` (seconds are dropped).
    public init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        self.init(hour: h, minute: m)
    }

    public var description: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (a: LocalTime, b: LocalTime) -> Bool { (a.hour, a.minute) < (b.hour, b.minute) }
}

/// A day with an optional wall-clock time: `2026-12-22` or `2026-12-24T17:00`.
/// Used for start dates, deadlines and absolute reminders.
public struct PlanDate: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var day: LocalDate
    public var time: LocalTime?

    public init(_ day: LocalDate, time: LocalTime? = nil) {
        self.day = day
        self.time = time
    }

    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let sep = t.firstIndex(where: { $0 == "T" || $0 == " " }) {
            guard let d = LocalDate(String(t[..<sep])) else { return nil }
            var timePart = String(t[t.index(after: sep)...])
            // A time zone suffix makes no sense for a floating time; tolerate and drop it.
            if timePart.hasSuffix("Z") { timePart.removeLast() }
            guard let time = LocalTime(timePart) else { return nil }
            self.init(d, time: time)
        } else {
            guard let d = LocalDate(t) else { return nil }
            self.init(d)
        }
    }

    public var description: String {
        if let time { return "\(day)T\(time)" }
        return day.description
    }

    public static func < (a: PlanDate, b: PlanDate) -> Bool {
        if a.day != b.day { return a.day < b.day }
        // A date without a time sorts before the same date with a time.
        switch (a.time, b.time) {
        case (nil, nil): return false
        case (nil, _): return true
        case (_, nil): return false
        case let (x?, y?): return x < y
        }
    }

    /// The instant this refers to in `calendar`'s time zone; date-only values use `defaultTime`.
    public func instant(in calendar: Calendar = .current, defaultTime: LocalTime = LocalTime(hour: 9, minute: 0)) -> Date {
        let t = time ?? defaultTime
        return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: t.hour, minute: t.minute))!
    }
}

/// Instant timestamps (`created`, `updated`, …) written as UTC ISO 8601 with second precision.
public enum Timestamp {
    public static func format(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle()) // 2026-12-21T09:14:00Z
    }

    /// Tolerant: accepts fractional seconds, offsets, or a bare date (midnight UTC).
    public static func parse(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let d = try? Date(t, strategy: .iso8601) { return d }
        if let d = try? Date(t, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
        if let day = LocalDate(t) {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "UTC")!
            return day.startOfDay(in: cal)
        }
        return nil
    }

    /// Drops sub-second precision so a value survives a write/read round trip unchanged.
    public static func truncated(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}
