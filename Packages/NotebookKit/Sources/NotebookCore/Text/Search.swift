import Foundation

/// What the user typed into a search field, split into words, quoted phrases and `#tag` filters.
///
/// Matching ignores case and diacritics ("cafe" finds "Café"). A record matches when every word or
/// phrase occurs in at least one of its fields and it carries every `#tag`.
public struct SearchQuery: Sendable, Hashable {
    /// Words and quoted phrases; all must occur.
    public var terms: [String]
    /// `#tag` filters (without the `#`); all must be present.
    public var tags: [String]

    public init(_ text: String) {
        var terms: [String] = [], tags: [String] = []
        for token in Self.tokenize(text) {
            if token.quoted {
                terms.append(token.text)
            } else if token.text.hasPrefix("#"), token.text.count > 1 {
                tags.append(String(token.text.dropFirst()))
            } else {
                terms.append(token.text)
            }
        }
        self.terms = terms
        self.tags = TagList.normalized(tags)
    }

    public var isEmpty: Bool { terms.isEmpty && tags.isEmpty }

    /// The longest term: a database pre-filter (`localizedStandardContains`) before `matches`.
    public var prefilterTerm: String? { terms.max { $0.count < $1.count } }

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Every term occurs in one of `fields`, and every tag filter is in `tags`.
    public func matches(fields: [String], tags recordTags: [String] = []) -> Bool {
        let lowered = Set(recordTags.map { $0.lowercased() })
        guard tags.allSatisfy({ lowered.contains($0.lowercased()) }) else { return false }
        return terms.allSatisfy { term in fields.contains { $0.range(of: term, options: Self.options) != nil } }
    }

    /// Whether any term occurs in `text` (used to rank title matches first).
    public func hasMatch(in text: String) -> Bool {
        terms.contains { text.range(of: $0, options: Self.options) != nil }
    }

    /// Non-overlapping ranges of every term in `text`, in order.
    public func ranges(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            var from = text.startIndex
            while from < text.endIndex, let r = text.range(of: term, options: Self.options, range: from..<text.endIndex) {
                found.append(r)
                from = r.upperBound
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for r in found {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    /// `text` cut into matching and non-matching pieces, for highlighting.
    public func segments(of text: String) -> [SearchSegment] {
        var out: [SearchSegment] = []
        var at = text.startIndex
        for r in ranges(in: text) {
            if at < r.lowerBound { out.append(SearchSegment(text: String(text[at..<r.lowerBound]), isMatch: false)) }
            out.append(SearchSegment(text: String(text[r]), isMatch: true))
            at = r.upperBound
        }
        if at < text.endIndex || out.isEmpty { out.append(SearchSegment(text: String(text[at...]), isMatch: false)) }
        return out
    }

    /// One line of `text` around the first match, at most `maxLength` characters, with "…" where it was cut.
    /// Nil when no term occurs in `text`.
    public func snippet(in text: String, maxLength: Int = 140, lead: Int = 40) -> [SearchSegment]? {
        guard let first = ranges(in: text).first else { return nil }
        // Work on one line: the match's own line keeps snippets readable.
        let lineStart = text[..<first.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        let lineEnd = text[first.upperBound...].firstIndex(of: "\n") ?? text.endIndex
        let line = text[lineStart..<lineEnd]

        var start = line.index(first.lowerBound, offsetBy: -lead, limitedBy: line.startIndex) ?? line.startIndex
        if start > line.startIndex {
            // Begin at a word boundary.
            if let space = line[start..<first.lowerBound].firstIndex(where: \.isWhitespace) { start = line.index(after: space) }
        }
        let end = line.index(start, offsetBy: maxLength, limitedBy: line.endIndex) ?? line.endIndex
        var piece = String(line[start..<end]).trimmingCharacters(in: .whitespaces)
        if start > line.startIndex { piece = "…" + piece }
        if end < line.endIndex { piece += "…" }
        return segments(of: piece)
    }

    private struct Token { var text: String; var quoted: Bool }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var inQuotes = false
        func flush(quoted: Bool) {
            let t = current.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { tokens.append(Token(text: t, quoted: quoted)) }
            current = ""
        }
        for ch in text {
            if ch == "\"" || ch == "“" || ch == "”" {
                flush(quoted: inQuotes)
                inQuotes.toggle()
            } else if ch.isWhitespace && !inQuotes {
                flush(quoted: false)
            } else {
                current.append(ch)
            }
        }
        flush(quoted: inQuotes)
        return tokens
    }
}

/// A piece of text in a search result, highlighted when it matched.
public struct SearchSegment: Sendable, Hashable {
    public var text: String
    public var isMatch: Bool

    public init(text: String, isMatch: Bool) {
        self.text = text
        self.isMatch = isMatch
    }
}
