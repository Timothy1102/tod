import Foundation

/// Web and mail addresses typed as plain text: `https://…`, `www.…`, `name@example.com`.
///
/// Nothing is stored for them. A note shows them as links while they stay plain text in the file, and a todo
/// lists the ones in its notes.
public enum WebLinks {
    public struct Match: Hashable, Sendable {
        /// In UTF-16 units, as text views count.
        public var range: NSRange
        public var url: URL
    }

    public static func find(in text: String) -> [Match] {
        // Most text has none of these, and the detector is far slower than looking for them.
        guard text.contains("://") || text.contains("@") || text.range(of: "www.", options: .caseInsensitive) != nil,
              let detector else { return [] }
        let ns = text as NSString
        return detector.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let url = m.url, let scheme = url.scheme?.lowercased() else { return nil }
            let typed = ns.substring(with: m.range).lowercased()
            // A bare "notes.md" or "report.in" is more often a file name than a site.
            let isAddress = switch scheme {
            case "http", "https": typed.hasPrefix("http") || typed.hasPrefix("www.")
            case "mailto": true
            // The app's own, exactly: "tod" is also how other apps' schemes start.
            default: FormerName.schemes.contains { $0.key == scheme || $0.value == scheme }
            }
            return isAddress ? Match(range: m.range, url: url) : nil
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
}

extension URL {
    /// Short enough for a button: "example.com/plan" or "tim@example.com".
    public var shortText: String {
        if scheme == "mailto" { return absoluteString.replacingOccurrences(of: "mailto:", with: "") }
        guard var host = host() else { return absoluteString }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = path()
        return path.isEmpty || path == "/" ? host : host + path
    }
}
