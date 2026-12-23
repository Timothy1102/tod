import Foundation

/// The app was called "Notebook" until December 2026. This is the one place that still knows that name, for what was
/// written then: the sync folder's manifest, links, and the Mac app's own data (`FormerAppData`).
///
/// Once no device has any of it left, delete this file and what the compiler then complains about.
/// (`Todo.nextOccurrenceID` contains the name too. That one has to stay.)
public enum FormerName {
    /// The manifest of a folder that no version since the rename has synced. The first one to do so renames it.
    public static let manifest = "notebook.json"

    /// The scheme links had, by the one they have now.
    static let schemes = ["tod": "notebook", "tod-dev": "notebook-dev"]

    /// A link from then as it would be written now. Any other URL is returned as it is.
    public static func current(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), let now = schemes.first(where: { $0.value == scheme })?.key,
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.scheme = now
        return c.url ?? url
    }

    /// The bundle ID this app had: `com.example.tod.dev` was `com.example.notebook.dev`.
    public static func bundleID(of current: String) -> String? {
        var parts = current.split(separator: ".", omittingEmptySubsequences: false)
        guard let i = parts.lastIndex(of: "tod") else { return nil }
        parts[i] = "notebook"
        return parts.joined(separator: ".")
    }
}
