import Foundation

/// Links into the app: `notebook://note/<id>`, `notebook://todo/<id>`, `notebook://list/today`,
/// `notebook://new/todo`, `notebook://new/note`, `notebook://search?q=…`, `notebook://daily` (today's note) (PLAN.md 3.4).
///
/// The Dev build uses the `notebook-dev` scheme so the two apps never open each other's links.
public enum DeepLink: Hashable, Sendable {
    case note(String)
    case todo(String)
    /// A built-in todo list by its raw name: inbox, today, upcoming, anytime, someday, logbook.
    case list(String)
    case newTodo
    case newNote
    case search(String)
    /// Today's daily note (made if needed).
    case daily

    public static let releaseScheme = "notebook"
    public static let debugScheme = "notebook-dev"

    /// Reads a link in either scheme (a Release link opened in the Dev build still parses; the
    /// system only delivers each scheme to its own app).
    public init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == Self.releaseScheme || scheme == Self.debugScheme,
              let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch (host, parts.first) {
        case ("note", let id?) where Self.isID(id): self = .note(id)
        case ("todo", let id?) where Self.isID(id): self = .todo(id)
        case ("list", let name?): self = .list(name.lowercased())
        case ("new", "todo"?), ("new", nil): self = .newTodo
        case ("new", "note"?): self = .newNote
        case ("daily", _): self = .daily
        case ("search", _):
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            self = .search(q ?? "")
        default: return nil
        }
    }

    public func url(scheme: String = DeepLink.releaseScheme) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        switch self {
        case .note(let id): c.host = "note"; c.path = "/\(id)"
        case .todo(let id): c.host = "todo"; c.path = "/\(id)"
        case .list(let name): c.host = "list"; c.path = "/\(name)"
        case .newTodo: c.host = "new"; c.path = "/todo"
        case .newNote: c.host = "new"; c.path = "/note"
        case .search(let q): c.host = "search"; c.queryItems = [URLQueryItem(name: "q", value: q)]
        case .daily: c.host = "daily"
        }
        return c.url!
    }

    /// Record IDs are UUIDs, but hand-made files may use other names; anything path-safe is accepted.
    static func isID(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 200 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
    }
}

/// Values the build writes into each target's Info.plist (see project.yml).
public enum BuildInfo {
    /// The URL scheme of this build (`notebook` or `notebook-dev`).
    public static var urlScheme: String {
        Bundle.main.object(forInfoDictionaryKey: "NotebookURLScheme") as? String ?? DeepLink.releaseScheme
    }

    /// The App Group shared by the app and its extensions, if this build has one.
    public static var appGroup: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "NotebookAppGroup") as? String, !g.isEmpty, !g.hasPrefix("$(") else { return nil }
        return g
    }
}
