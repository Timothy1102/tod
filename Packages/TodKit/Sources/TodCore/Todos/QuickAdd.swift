import Foundation

/// Natural-language quick add: `Call the bank tomorrow 5pm !high #finance @Errands due fri`.
///
/// Recognises, anywhere in the text:
/// - dates: `today`, `tomorrow`/`tmrw`, weekdays (`fri`, `friday`, `next fri`), `this weekend`, `next week`,
///   `next month`, `in 3 days` / `in a week`, `21 dec` / `dec 21` / `december 21st` (+ optional year), `2026-12-24`,
///   `12/1` or `12/1/27` (day or month first, as your region writes dates)
/// - times: `5pm`, `5:30 pm`, `17:00`, `noon`, `at 5` — with or next to a date, optionally after `at`
///
/// A lone weekday in the middle of the text describes something ("Buy Saturday newspaper") and is left alone.
/// It is a date at the start or end, after `on`, `this`, `next`, `due` or `by`, with a time, or before a word like `from`.
///
/// Also:
/// - `due …`, `by …`, `deadline …` for the deadline; otherwise a date is the start date ("when")
/// - `every day`, `every 2 weeks`, `every mon and thu`, `every weekday`, `every 15th`, `every 24 dec`,
///   `every 3 days after completion` (or `every! 3 days`) for repeating todos
/// - `someday`, `!`, `!!`, `!!!`, `!low`, `!med`, `!high`, `#tag`, `@project` (matched against known projects)
///
/// Every recognised piece is a `Token`, so the UI can show it as a chip and the user can dismiss a
/// misparse: pass the dismissed token texts in `ignoring` and they stay part of the title.
public struct QuickAddParser: Sendable {
    public struct Project: Sendable, Hashable {
        public var id: String
        public var title: String
        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public var today: LocalDate
    public var calendar: Calendar
    public var projects: [Project]
    /// Lowercased token texts the user dismissed.
    public var ignoring: Set<String>
    /// `12/1` is 1 December, not 12 January.
    public var writesMonthFirst: Bool

    public init(today: LocalDate = .today(), calendar: Calendar = .current, projects: [Project] = [], ignoring: Set<String> = [],
                locale: Locale = .current) {
        self.today = today
        self.calendar = calendar
        self.projects = projects
        self.ignoring = ignoring
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? ""
        writesMonthFirst = (order.firstIndex(of: "M") ?? order.endIndex) < (order.firstIndex(of: "d") ?? order.endIndex)
    }

    public func parse(_ text: String) -> QuickAddResult {
        var p = Pass(parser: self, words: Self.words(in: text))
        p.run()
        return p.result(text: text)
    }

    // MARK: Words

    struct Word {
        var text: Substring
        /// Lowercased, trailing `,;.` removed.
        var key: String
        var range: Range<String.Index>
    }

    static func words(in text: String) -> [Word] {
        var out: [Word] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard !text[i].isWhitespace else { i = text.index(after: i); continue }
            var j = i
            while j < text.endIndex, !text[j].isWhitespace { j = text.index(after: j) }
            let w = text[i..<j]
            var key = w.lowercased()
            while let last = key.last, ",;.".contains(last) { key.removeLast() }
            out.append(Word(text: w, key: key, range: i..<j))
            i = j
        }
        return out
    }
}

public struct QuickAddResult: Sendable, Hashable {
    public enum Field: Sendable, Hashable {
        case start, deadline, someday, priority, project, recurrence
        case tag(String)
    }

    public struct Token: Sendable, Hashable {
        public var field: Field
        /// The words as typed (e.g. `tomorrow 5pm`).
        public var text: String
        public var range: Range<String.Index>
    }

    /// The text with every recognised token removed.
    public var title: String
    public var start: PlanDate?
    public var deadline: PlanDate?
    public var someday = false
    public var priority: Priority?
    public var tags: [String] = []
    public var projectID: String?
    public var recurrence: Recurrence?
    public var tokens: [Token] = []

    /// Token texts behind one field, for dismissing its chip.
    public func texts(for field: Field) -> [String] {
        tokens.filter { $0.field == field }.map(\.text)
    }

    /// Fills the todo's fields from the parse. A start time adds a reminder at the start time.
    public func apply(to todo: inout Todo) {
        todo.title = title
        if someday {
            todo.someday = true
            todo.start = nil
        }
        if let start {
            todo.start = start
            todo.someday = false
            if start.time != nil, !todo.reminders.contains(.beforeStart(.zero)) {
                todo.reminders.append(.beforeStart(.zero))
            }
        }
        if let deadline { todo.deadline = deadline }
        if let recurrence {
            // The parser gave the first date; the rule keeps its days whatever that date is.
            todo.someday = false
            todo.recurrence = recurrence.anchored(to: (todo.start ?? todo.deadline)?.day ?? .today()).value
        }
        if let priority { todo.priority = priority }
        if !tags.isEmpty { todo.tags = TagList.normalized(todo.tags + tags) }
        if let projectID { todo.project = projectID }
    }
}

// MARK: - The parse

private struct Pass {
    let parser: QuickAddParser
    let words: [QuickAddParser.Word]
    var consumed: [Bool]
    var r = QuickAddResult(title: "")
    /// A time with no date, applied to the start date (today if none) at the end.
    var loneTime: (LocalTime, [QuickAddResult.Token])?

    init(parser: QuickAddParser, words: [QuickAddParser.Word]) {
        self.parser = parser
        self.words = words
        consumed = Array(repeating: false, count: words.count)
    }

    var today: LocalDate { parser.today }
    var calendar: Calendar { parser.calendar }

    mutating func run() {
        var i = 0
        while i < words.count {
            if let n = match(at: i) { i += n } else { i += 1 }
        }
        // A repeating todo starts on the first day its rule allows, unless a date was typed.
        if let rule = r.recurrence, r.start == nil, r.deadline == nil {
            r.start = PlanDate(rule.first(onOrAfter: today, calendar: calendar))
            r.someday = false
        }
        if let (time, tokens) = loneTime {
            if r.start == nil {
                r.start = PlanDate(today, time: time)
                commit(tokens)
            } else if r.start?.time == nil {
                r.start?.time = time
                commit(tokens)
            }
        }
    }

    func result(text: String) -> QuickAddResult {
        var out = r
        out.title = words.indices.filter { !consumed[$0] }.map { String(words[$0].text) }.joined(separator: " ")
        // Nothing left for a title (e.g. just "tomorrow"): take the text literally.
        if out.title.trimmingCharacters(in: .whitespaces).isEmpty {
            return QuickAddResult(title: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        out.tokens.sort { $0.range.lowerBound < $1.range.lowerBound }
        return out
    }

    // MARK: Matching

    /// Tries every pattern at word `i`. Returns the number of words it consumed.
    mutating func match(at i: Int) -> Int? {
        let w = words[i]
        if w.key.hasPrefix("#") {
            let tag = String(w.key.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ",;.!?:"))
            let original = String(w.text.dropFirst().prefix(tag.count))
            guard tag.contains(where: \.isLetter) else { return nil }
            return take(i, 1, .tag(original)) { $0.tags.append(original) }
        }
        if w.key.hasPrefix("!"), r.priority == nil, let p = Self.priority(w.key), p != .none {
            return take(i, 1, .priority) { $0.priority = p }
        }
        if w.key.hasPrefix("@"), r.projectID == nil, let (project, n) = project(at: i) {
            return take(i, n, .project) { $0.projectID = project.id }
        }
        if w.key == "every" || w.key == "every!", r.recurrence == nil, let (rule, n) = recurrence(at: i) {
            return take(i, n, .recurrence) { $0.recurrence = rule }
        }
        if w.key == "someday", !r.someday {
            return take(i, 1, .someday) { $0.someday = true }
        }
        return datePhrase(at: i)
    }

    static func priority(_ key: String) -> Priority? {
        let rest = key.dropFirst()
        switch rest {
        case "": return .low
        case "!": return .medium
        case "!!": return .high
        default: return rest.hasPrefix("!") ? nil : Priority(loose: String(rest))
        }
    }

    /// The longest known project title after `@`, or a project whose title starts with the word.
    func project(at i: Int) -> (QuickAddParser.Project, Int)? {
        func norm(_ s: some StringProtocol) -> String {
            s.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
                .split(separator: " ").joined(separator: " ")
        }
        let first = String(words[i].key.dropFirst())
        guard !first.isEmpty else { return nil }
        var best: (QuickAddParser.Project, Int)?
        for p in parser.projects {
            let title = norm(p.title)
            let n = title.split(separator: " ").count
            guard n > 0, i + n <= words.count else { continue }
            let typed = norm(([first] + words[(i + 1)..<(i + n)].map(\.key)).joined(separator: " "))
            if typed == title, n > (best?.1 ?? 0) { best = (p, n) }
        }
        if let best { return best }
        let typed = norm(first)
        return parser.projects.first { norm($0.title).hasPrefix(typed) }.map { ($0, 1) }
    }

    /// `[due|by|deadline] [on|at] <day> [[at] <time>]` or `… <time> [on] <day>`, or a lone time.
    mutating func datePhrase(at i: Int) -> Int? {
        var j = i
        var isDeadline = false
        if ["due", "by", "deadline"].contains(words[i].key) {
            isDeadline = true
            j += 1
        }
        let isAnnounced = isDeadline || (j < words.count && words[j].key == "on")
        if j < words.count, ["on", "at"].contains(words[j].key) { j += 1 }
        guard j < words.count else { return nil }

        var day: LocalDate?
        var time: LocalTime?
        if let (d, n) = self.day(at: j) {
            day = d
            let isLoneWeekday = n == 1 && Self.weekdays[words[j].key] != nil
            j += n
            if let (t, n) = timeAfter(j) { time = t; j += n }
            if isLoneWeekday, !isAnnounced, time == nil, !saysWhen(i, j) { return nil }
        } else if let (t, n) = self.time(at: j) ?? bareHour(at: j) {
            time = t
            j += n
            var k = j
            if k < words.count, words[k].key == "on" { k += 1 }
            if let (d, n) = self.day(at: k) { day = d; j = k + n }
        } else {
            return nil
        }

        let n = j - i
        let field: QuickAddResult.Field = isDeadline ? .deadline : .start
        if day == nil, !isDeadline, let time {
            // A lone time: decided at the end, once any date in the text is known.
            if isIgnored(i, n) { return n }
            guard loneTime == nil else { return nil }
            loneTime = (time, [token(i, n, .start)])
            return n
        }
        let value = PlanDate(day ?? today, time: time)
        if isDeadline {
            guard r.deadline == nil else { return nil }
            return take(i, n, field) { $0.deadline = value }
        }
        guard r.start == nil else { return nil }
        return take(i, n, field) { $0.start = value }
    }

    func timeAfter(_ j: Int) -> (LocalTime, Int)? {
        var k = j
        if k < words.count, words[k].key == "at" { k += 1 }
        guard let (t, n) = time(at: k) ?? bareHour(at: k) else { return nil }
        return (t, k - j + n)
    }

    /// Whether the weekday in words `i..<j` says when, rather than what: it opens or closes the title, or the title
    /// goes on with something like "from Aldi" ("Buy milk friday from Aldi", but not "Buy Saturday newspaper").
    func saysWhen(_ i: Int, _ j: Int) -> Bool {
        if words.indices.prefix(i).allSatisfy({ consumed[$0] }) { return true }
        if let next = key(j), Self.connectors.contains(next) { return true }
        // Nothing but other tokens behind it.
        var rest = self, k = j
        while k < words.count {
            guard let n = rest.match(at: k) else { return false }
            k += n
        }
        return true
    }

    static let connectors: Set<String> = ["after", "and", "at", "before", "for", "from", "in", "or", "to", "with"]

    // MARK: Repeating

    /// `every …` starting at word `i`: the rule and how many words it took.
    func recurrence(at i: Int) -> (Recurrence, Int)? {
        var j = i + 1
        var interval = 1
        if let k = key(j) {
            if k == "other" || k == "second" { interval = 2; j += 1 }
            else if let n = Int(k), (1...999).contains(n), key(j + 1).flatMap(Self.unit) != nil { interval = n; j += 1 }
        }
        guard let w = key(j) else { return nil }
        var rule: Recurrence
        if let unit = Self.unit(w) {
            rule = Recurrence(unit, interval: interval)
            j += 1
            // `every week on mon and thu`, `every month on the 15th`
            var k = j
            if key(k) == "on" { k += 1 }
            if key(k) == "the" { k += 1 }
            if k > j, unit == .week, let (days, n) = weekdayList(at: k) {
                rule.weekdays = days
                j = k + n
            } else if k > j, unit == .month, let d = key(k).flatMap(Self.ordinalDay) {
                rule.day = d
                j = k + 1
            }
        } else if w == "weekday" || w == "weekdays" {
            rule = Recurrence(.week, interval: interval, on: Weekday.weekdays)
            j += 1
        } else if w == "weekend" || w == "weekends" {
            rule = Recurrence(.week, interval: interval, on: [.sat])
            j += 1
        } else if let (days, n) = weekdayList(at: j) {
            rule = Recurrence(.week, interval: interval, on: days)
            j += n
        } else if let (date, n) = monthDay(at: j) {
            rule = Recurrence(.year, interval: interval, day: date.day, month: date.month)
            j += min(n, 2)
        } else if let d = Self.ordinalDay(w) {
            rule = Recurrence(.month, interval: interval, day: d)
            j += 1
        } else {
            return nil
        }
        // Counted from completion: only a plain interval makes sense.
        let plain = rule.weekdays.isEmpty && rule.day == nil
        if plain, key(j) == "after", key(j + 1) == "completion" || key(j + 1) == "completing" || key(j + 1) == "done" {
            rule.afterCompletion = true
            j += 2
        } else if plain, words[i].key == "every!" {
            rule.afterCompletion = true
        }
        return (rule, j - i)
    }

    static func unit(_ w: String) -> Recurrence.Unit? {
        switch w {
        case "day", "days": .day
        case "week", "weeks": .week
        case "month", "months": .month
        case "year", "years": .year
        default: nil
        }
    }

    /// `15th`, `1st` (a bare number is not a day: "every 15 pages").
    static func ordinalDay(_ w: String) -> Int? {
        guard let suffix = ["st", "nd", "rd", "th"].first(where: w.hasSuffix), let d = Int(w.dropLast(suffix.count)),
              (1...31).contains(d) else { return nil }
        return d
    }

    /// `mon`, `mon and thu`, `mon, wed, fri`, `mon wed fri`.
    func weekdayList(at j: Int) -> (Set<Weekday>, Int)? {
        var days: Set<Weekday> = []
        var k = j
        while k < words.count {
            var next = k
            if !days.isEmpty, ["and", "&"].contains(words[k].key) { next += 1 }
            guard let name = key(next), let n = Self.weekdays[name] ?? Self.weekdays[String(name.dropLast(name.hasSuffix("s") ? 1 : 0))] else { break }
            days.insert(Weekday(calendarNumber: n))
            k = next + 1
        }
        return days.isEmpty ? nil : (days, k - j)
    }

    // MARK: Days

    static let weekdays: [String: Int] = [ // Calendar weekday numbers: 1 = Sunday
        "sun": 1, "sunday": 1, "mon": 2, "monday": 2, "tue": 3, "tues": 3, "tuesday": 3, "wed": 4, "wednesday": 4,
        "thu": 5, "thur": 5, "thurs": 5, "thursday": 5, "fri": 6, "friday": 6, "sat": 7, "saturday": 7,
    ]

    static let months: [String: Int] = [
        "jan": 1, "january": 1, "feb": 2, "february": 2, "mar": 3, "march": 3, "apr": 4, "april": 4, "may": 5,
        "jun": 6, "june": 6, "jul": 7, "july": 7, "aug": 8, "august": 8, "sep": 9, "sept": 9, "september": 9,
        "oct": 10, "october": 10, "nov": 11, "november": 11, "dec": 12, "december": 12,
    ]

    func key(_ j: Int) -> String? { j < words.count ? words[j].key : nil }

    func day(at j: Int) -> (LocalDate, Int)? {
        guard let w = key(j) else { return nil }
        switch w {
        case "today": return (today, 1)
        case "tomorrow", "tmrw", "tmr", "tomorow": return (today.adding(days: 1, calendar: calendar), 1)
        case "weekend": return (weekday(7, includingToday: true), 1)
        default: break
        }
        if let wd = Self.weekdays[w] { return (weekday(wd, includingToday: true), 1) }
        if w == "this", let next = key(j + 1) {
            if let wd = Self.weekdays[next] { return (weekday(wd, includingToday: true), 2) }
            if next == "weekend" { return (weekday(7, includingToday: true), 2) }
        }
        if w == "next", let next = key(j + 1) {
            if let wd = Self.weekdays[next] { return (nextWeek(weekday: wd), 2) }
            if next == "week" { return (nextWeek(weekday: 2), 2) }
            if next == "weekend" { return (nextWeek(weekday: 7), 2) }
            if next == "month" { return (firstOfNextMonth(), 2) }
        }
        if w == "in", let (d, n) = relative(at: j + 1) { return (d, n + 1) }
        if let d = LocalDate(w), w.count == 10 { return (d, 1) }
        if let d = slashed(w) { return (d, 1) }
        return monthDay(at: j)
    }

    /// `12/1`, `12/1/27`, `12/1/2027`: day or month first, as the region writes dates. Where only the other way round
    /// is a date (`24/12` in the US), it is that.
    func slashed(_ w: String) -> LocalDate? {
        let parts = w.split(separator: "/", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0.allSatisfy(\.isASCII) }), let a = Int(parts[0]), let b = Int(parts[1]),
              parts[0].count <= 2, parts[1].count <= 2 else { return nil }
        var year: Int?
        if parts.count == 3 {
            guard let y = Int(parts[2]), parts[2].count == 2 || parts[2].count == 4 else { return nil }
            year = y < 100 ? 2000 + y : y
        }
        func date(_ month: Int, _ day: Int) -> LocalDate? {
            guard (1...12).contains(month), (1...31).contains(day) else { return nil }
            if let year { return valid(year, month, day) }
            guard let this = valid(today.year, month, day) else { return nil }
            return this >= today ? this : valid(today.year + 1, month, day)
        }
        return parser.writesMonthFirst ? date(a, b) ?? date(b, a) : date(b, a) ?? date(a, b)
    }

    /// `3 days`, `a week`, `2 weeks`, `a month`.
    func relative(at j: Int) -> (LocalDate, Int)? {
        guard let a = key(j), let unit = key(j + 1) else { return nil }
        let n: Int
        if let v = Int(a), v >= 0, v < 1000 { n = v } else if ["a", "an", "one"].contains(a) { n = 1 } else { return nil }
        let component: Calendar.Component
        switch unit {
        case "day", "days": component = .day
        case "week", "weeks": component = .weekOfYear
        case "month", "months": component = .month
        case "year", "years": component = .year
        default: return nil
        }
        let date = calendar.date(byAdding: component, value: n, to: today.startOfDay(in: calendar))!
        return (LocalDate(date, calendar: calendar), 2)
    }

    /// `21 dec`, `21st december`, `dec 21`, `december 21st`, each optionally followed by a year.
    func monthDay(at j: Int) -> (LocalDate, Int)? {
        func dayNumber(_ s: String?) -> Int? {
            guard var s else { return nil }
            for suffix in ["st", "nd", "rd", "th"] where s.hasSuffix(suffix) { s.removeLast(2) }
            guard let d = Int(s), (1...31).contains(d) else { return nil }
            return d
        }
        var month: Int?, dayNum: Int?
        if let m = key(j).flatMap({ Self.months[$0] }), let d = dayNumber(key(j + 1)) {
            month = m; dayNum = d
        } else if let d = dayNumber(key(j)), let m = key(j + 1).flatMap({ Self.months[$0] }) {
            month = m; dayNum = d
        }
        guard let month, let dayNum else { return nil }
        if let y = key(j + 2).flatMap(Int.init), (2000...2200).contains(y), let date = valid(y, month, dayNum) {
            return (date, 3)
        }
        // Without a year: the next time that day comes round (today counts).
        guard let thisYear = valid(today.year, month, dayNum) else { return nil }
        if thisYear >= today { return (thisYear, 2) }
        return valid(today.year + 1, month, dayNum).map { ($0, 2) }
    }

    func valid(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? {
        let c = DateComponents(year: y, month: m, day: d)
        guard c.isValidDate(in: calendar) else { return nil }
        return LocalDate(year: y, month: m, day: d)
    }

    /// The next day with this weekday (1 = Sunday).
    func weekday(_ wd: Int, includingToday: Bool) -> LocalDate {
        let current = calendar.component(.weekday, from: today.startOfDay(in: calendar))
        var ahead = (wd - current + 7) % 7
        if ahead == 0 && !includingToday { ahead = 7 }
        return today.adding(days: ahead, calendar: calendar)
    }

    /// That weekday in next week (weeks start on Monday).
    func nextWeek(weekday wd: Int) -> LocalDate {
        let current = calendar.component(.weekday, from: today.startOfDay(in: calendar))
        let mondayOffset = -((current + 5) % 7) // days back to this week's Monday
        let nextMonday = today.adding(days: mondayOffset + 7, calendar: calendar)
        return nextMonday.adding(days: (wd + 5) % 7, calendar: calendar)
    }

    func firstOfNextMonth() -> LocalDate {
        today.month == 12 ? LocalDate(year: today.year + 1, month: 1, day: 1) : LocalDate(year: today.year, month: today.month + 1, day: 1)
    }

    // MARK: Times

    /// `5pm`, `5:30pm`, `5 pm`, `5.30 am`, `17:00`, `noon`.
    func time(at j: Int) -> (LocalTime, Int)? {
        guard let w = key(j) else { return nil }
        if w == "noon" || w == "midday" { return (LocalTime(hour: 12, minute: 0), 1) }
        for suffix in ["am", "pm", "a.m", "p.m"] where w.hasSuffix(suffix) && w.count > suffix.count {
            if let t = clock(String(w.dropLast(suffix.count)), meridiem: suffix.first!) { return (t, 1) }
        }
        if let next = key(j + 1), ["am", "pm", "a.m", "p.m"].contains(next), let t = clock(w, meridiem: next.first!) {
            return (t, 2)
        }
        // 24-hour clock needs the colon, so plain numbers in a title stay text.
        if w.contains(":"), let t = LocalTime(w), w.split(separator: ":").count == 2, w.split(separator: ":")[1].count == 2 {
            return (t, 1)
        }
        return nil
    }

    /// `at 5`: the hour you are more likely awake, so 1 to 6 are in the afternoon. Only right after `at`, and not when
    /// something is being counted ("at 5 places").
    func bareHour(at j: Int) -> (LocalTime, Int)? {
        guard j > 0, key(j - 1) == "at", let w = key(j), w.count <= 2, let h = Int(w), (1...23).contains(h) else { return nil }
        if let next = key(j + 1), let first = next.first, first.isLetter, !["on", "every", "due", "by", "deadline"].contains(next), day(at: j + 1) == nil {
            return nil
        }
        return (LocalTime(hour: h <= 6 ? h + 12 : h, minute: 0), 1)
    }

    func clock(_ s: String, meridiem: Character) -> LocalTime? {
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard (1...2).contains(parts.count), let h = Int(parts[0]), (1...12).contains(h) else { return nil }
        var m = 0
        if parts.count == 2 {
            guard parts[1].count == 2, let v = Int(parts[1]), (0...59).contains(v) else { return nil }
            m = v
        }
        let hour = meridiem == "a" ? (h == 12 ? 0 : h) : (h == 12 ? 12 : h + 12)
        return LocalTime(hour: hour, minute: m)
    }

    // MARK: Bookkeeping

    func text(_ i: Int, _ n: Int) -> String {
        let range = words[i].range.lowerBound..<words[i + n - 1].range.upperBound
        return String(words[i].text.base[range])
    }

    func isIgnored(_ i: Int, _ n: Int) -> Bool {
        parser.ignoring.contains(text(i, n).lowercased())
    }

    func token(_ i: Int, _ n: Int, _ field: QuickAddResult.Field) -> QuickAddResult.Token {
        QuickAddResult.Token(field: field, text: text(i, n),
                             range: words[i].range.lowerBound..<words[i + n - 1].range.upperBound)
    }

    /// Consumes words `i..<i+n` as one token unless the user dismissed it. A dismissed match is
    /// skipped as a whole, so its words don't come back as a shorter chip.
    mutating func take(_ i: Int, _ n: Int, _ field: QuickAddResult.Field, _ apply: (inout QuickAddResult) -> Void) -> Int {
        if isIgnored(i, n) { return n }
        apply(&r)
        commit([token(i, n, field)])
        return n
    }

    mutating func commit(_ tokens: [QuickAddResult.Token]) {
        for t in tokens {
            r.tokens.append(t)
            for k in words.indices where words[k].range.lowerBound >= t.range.lowerBound && words[k].range.upperBound <= t.range.upperBound {
                consumed[k] = true
            }
        }
    }
}
