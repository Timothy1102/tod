import Foundation

/// Remembers the sync folder the user picked, across launches and reinstalls.
///
/// A free-signed app has no iCloud entitlement, so it cannot address iCloud Drive itself;
/// it can keep using a folder the user picked in the system folder picker by storing a bookmark.
public struct FolderBookmark: Sendable {
    public enum Error: Swift.Error { case noFolder, cannotAccess }

    public let defaultsKey: String

    public init(defaultsKey: String) {
        self.defaultsKey = defaultsKey
    }

    private var defaults: UserDefaults { .standard }

    public var hasFolder: Bool { defaults.data(forKey: defaultsKey) != nil }

    /// Call with the URL from the folder picker (while its security scope is active).
    public func save(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try url.bookmarkData(options: Self.creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            // Unsandboxed Mac builds may refuse security-scoped bookmarks; a plain one is enough there.
            data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        defaults.set(data, forKey: defaultsKey)
    }

    public func clear() {
        defaults.removeObject(forKey: defaultsKey)
    }

    /// Resolves the bookmark and starts security-scoped access. Keep the returned
    /// `Access` alive for as long as the folder is in use.
    public func open() throws -> Access {
        guard let data = defaults.data(forKey: defaultsKey) else { throw Error.noFolder }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: data, options: Self.resolutionOptions, relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        let accessing = url.startAccessingSecurityScopedResource()
        if stale {
            // Refresh while we have access; a stale bookmark still resolves but should be replaced.
            try? save(url)
        }
        return Access(url: url, isScoped: accessing)
    }

    public final class Access: Sendable {
        public let url: URL
        let isScoped: Bool

        init(url: URL, isScoped: Bool) {
            self.url = url
            self.isScoped = isScoped
        }

        deinit {
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    #if os(macOS)
    private static let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let creationOptions: URL.BookmarkCreationOptions = []
    private static let resolutionOptions: URL.BookmarkResolutionOptions = []
    #endif
}
