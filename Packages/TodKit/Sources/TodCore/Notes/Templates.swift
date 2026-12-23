import Foundation

/// What kind of template a note is (`template:` in its front matter).
public enum TemplateKind: String, Sendable, Hashable, CaseIterable {
    /// A template you pick when creating a note (`template: true`).
    case note
    /// The template new daily notes start from (`template: daily`).
    case daily

    /// Tolerant read: `true`/`yes` or any other text means an ordinary template, `daily` the daily one,
    /// `false`/null none.
    public init?(_ v: FMValue) {
        if let b = v.boolValue {
            guard b else { return nil }
            self = .note
            return
        }
        guard let s = v.scalarText?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty else { return nil }
        self = s == "daily" ? .daily : .note
    }

    var value: FMValue {
        switch self {
        case .note: .bool(true)
        case .daily: .string("daily")
        }
    }
}

/// Note templates (PLAN.md 3.1): notes marked `template:`, copied into new notes with their
/// placeholders filled in.
///
/// Placeholders, in the title and the body:
/// - `{{date}}` the day, e.g. "21 Dec 2026"; `{{date:yyyy-MM-dd}}` with a custom format
/// - `{{time}}` the time, e.g. "09:14"
/// - `{{weekday}}` e.g. "Monday"
/// - `{{title}}` the new note's title (in the body)
public enum NoteTemplates {
    public static func expand(_ text: String, date: Date, title: String? = nil, calendar: Calendar = .current,
                              locale: Locale = .current) -> String {
        guard text.contains("{{") else { return text }
        return text.replacing(/\{\{\s*([A-Za-z]+)(?:\s*:\s*([^}]*?))?\s*\}\}/) { m -> String in
            let format = m.output.2.map(String.init)
            switch m.output.1.lowercased() {
            case "date":
                if let format, !format.isEmpty { return formatted(date, format: format, calendar: calendar, locale: locale) }
                var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar)
                style.timeZone = calendar.timeZone
                return date.formatted(style)
            case "time":
                var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
                style.timeZone = calendar.timeZone
                return date.formatted(style)
            case "weekday":
                return formatted(date, format: "EEEE", calendar: calendar, locale: locale)
            case "title":
                return title ?? String(m.output.0)
            default:
                return String(m.output.0)
            }
        }
    }

    /// The template as a list shows it: "Meeting ‹date›" rather than "Meeting {{date}}".
    public static func readable(_ text: String) -> String {
        guard text.contains("{{") else { return text }
        return text.replacing(/\{\{\s*([A-Za-z]+)(?:\s*:\s*[^}]*?)?\s*\}\}/) { m -> String in
            switch m.output.1.lowercased() {
            case "date": String(localized: "‹date›")
            case "time": String(localized: "‹time›")
            case "weekday": String(localized: "‹weekday›")
            case "title": String(localized: "‹title›")
            default: String(m.output.0)
            }
        }
    }

    private static func formatted(_ date: Date, format: String, calendar: Calendar, locale: Locale) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.dateFormat = format
        return f.string(from: date)
    }

    /// A new note made from `template`: title and body with placeholders filled in, the template's
    /// tags, and none of its anchors (each `^id` must stay unique to one line).
    public static func instantiate(_ template: Note, id: String = newRecordID(), folder: String? = nil, now: Date = .now,
                                   calendar: Calendar = .current, locale: Locale = .current) -> Note {
        let title = expand(template.title, date: now, calendar: calendar, locale: locale)
        var doc = BlockDocument(markdown: expand(template.body, date: now, title: title, calendar: calendar, locale: locale))
        for i in doc.blocks.indices { doc.blocks[i].id = nil }
        return Note(id: id, title: title, body: doc.markdown, folder: folder, tags: template.tags, now: now)
    }

    /// Templates offered when there are none yet.
    public static func starters(now: Date = .now) -> [Note] {
        [
            Note(title: String(localized: "Meeting {{date}}"), body: """
                **Attendees:** 

                ## Agenda

                - 

                ## Notes

                

                ## Action items

                - [ ] 
                """, tags: ["meeting"], now: now),
            Note(title: String(localized: "Weekly review {{date}}"), body: """
                ## What went well

                - 

                ## What didn’t

                - 

                ## Next week

                - [ ] 
                """, tags: ["review"], now: now),
            Note(title: String(localized: "Daily note"), body: """
                ## Plan

                - [ ] 

                ## Notes

                
                """, now: now),
        ].enumerated().map { i, n in
            var n = n
            n.template = i == 2 ? .daily : .note
            return n
        }
    }
}

/// Daily notes (PLAN.md 3.1): one note per day, made when you first open it.
///
/// A daily note's ID is derived from its day (`daily-2026-12-21`), so two devices that each make
/// today's note while offline make the same file, and sync merges them instead of keeping two notes.
public enum DailyNote {
    public static func id(for day: LocalDate) -> String { "daily-\(day)" }

    public static func day(fromID id: String) -> LocalDate? {
        guard id.hasPrefix("daily-") else { return nil }
        return LocalDate(String(id.dropFirst(6)))
    }

    /// "Mon, 21 Dec 2026" (short enough to fit an iPhone's title line).
    public static func title(for day: LocalDate, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar).weekday(.abbreviated).day().month(.abbreviated).year()
        style.timeZone = calendar.timeZone
        return day.startOfDay(in: calendar).formatted(style)
    }

    /// A new daily note for `day`, from `template` if there is one (its title is not used: daily notes
    /// are titled by their date).
    public static func make(for day: LocalDate, template: Note?, now: Date = .now, calendar: Calendar = .current,
                            locale: Locale = .current) -> Note {
        let date = day.startOfDay(in: calendar).addingTimeInterval(12 * 3600)
        let title = title(for: day, calendar: calendar, locale: locale)
        var note: Note
        if let template {
            note = NoteTemplates.instantiate(template, id: id(for: day), now: now, calendar: calendar, locale: locale)
            note.title = title
            var doc = BlockDocument(markdown: NoteTemplates.expand(template.body, date: date, title: title, calendar: calendar, locale: locale))
            for i in doc.blocks.indices { doc.blocks[i].id = nil }
            note.body = doc.markdown
        } else {
            note = Note(id: id(for: day), title: title, now: now)
        }
        note.daily = day
        return note
    }
}

/// Linking a checklist line in a note to a todo (PLAN.md 3.2, 6.2): the line carries an anchor
/// (`- [ ] Send the email ^t-91b2`) and the todo's `source` names the note and that anchor.
public enum LineTodoLink {
    /// A new anchor for a line: `t-` and six hex digits.
    public static func newAnchor() -> String {
        "t-" + String(UInt32.random(in: 0...0xFFFFFF), radix: 16).leftPadded(to: 6)
    }

    /// The line's text as a todo title: one line, no formatting.
    public static func title(of block: Block) -> String {
        block.content.plainText.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Updates the line anchored `anchor` in a note body to match the todo (checked when the todo is no
    /// longer open; text when the todo's title changed). Returns the new body, or nil if nothing changed
    /// or the line is gone.
    public static func applying(_ todo: Todo, toNoteBody body: String, anchor: String) -> String? {
        var doc = BlockDocument(markdown: body)
        guard let i = doc.blocks.firstIndex(where: { $0.id == anchor }) else { return nil }
        var block = doc.blocks[i]
        var changed = false
        if case .checklist(let checked) = block.kind, checked == todo.status.isOpen {
            block.kind = .checklist(checked: !todo.status.isOpen)
            changed = true
        }
        let title = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, block.kind.hasInlineMarks, Self.title(of: block) != title {
            block.content = InlineText(title)
            changed = true
        }
        guard changed else { return nil }
        doc.blocks[i] = block
        return doc.markdown
    }

    /// The anchored lines of a note body: anchor → (title, checked state; nil for lines that are not checklist items).
    public static func lines(inNoteBody body: String) -> [String: (title: String, checked: Bool?)] {
        guard body.contains("^") else { return [:] }
        var out: [String: (String, Bool?)] = [:]
        for block in BlockDocument(markdown: body).blocks {
            guard let id = block.id else { continue }
            var checked: Bool?
            if case .checklist(let c) = block.kind { checked = c }
            out[id] = (title(of: block), checked)
        }
        return out
    }
}

private extension String {
    func leftPadded(to n: Int) -> String { count >= n ? self : String(repeating: "0", count: n - count) + self }
}
