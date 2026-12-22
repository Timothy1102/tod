import Foundation

/// How well a command palette entry fits what was typed. Ignores case and diacritics.
public enum PaletteMatch {
    /// A score (higher is better), or nil when it doesn't match.
    ///
    /// Every word typed must match: the start of the title, the start of a word in it, the inside of a word,
    /// or, for one word without spaces, letters in order that begin words ("nt" → "New Todo").
    /// `keywords` match too, but count less than the title.
    public static func score(_ query: String, title: String, keywords: String = "") -> Int? {
        let words = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return 0 }
        let t = fold(title), k = fold(keywords)
        var total = 0
        for w in words {
            if let s = score(word: w, in: t) { total += s }
            else if let s = score(word: w, in: k) { total += s / 3 }
            else if words.count == 1, w.count >= 2, matchesInitials(w, t) { total += 40 }
            else { return nil }
        }
        if t == fold(query).trimmingCharacters(in: .whitespaces) { total += 100 }
        // Of equal matches, the shorter title is closer to what was typed.
        return total * 100 - min(t.count, 99)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "d")
    }

    private static func score(word: String, in text: String) -> Int? {
        if text.hasPrefix(word) { return 100 }
        var inside = false
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            if r.lowerBound > text.startIndex, !text[text.index(before: r.lowerBound)].isLetter,
               !text[text.index(before: r.lowerBound)].isNumber { return 80 }
            inside = true
            from = text.index(after: r.lowerBound)
        }
        return inside ? 30 : nil
    }

    private static func matchesInitials(_ word: String, _ text: String) -> Bool {
        let initials = text.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)
        return String(initials).hasPrefix(word)
    }
}
