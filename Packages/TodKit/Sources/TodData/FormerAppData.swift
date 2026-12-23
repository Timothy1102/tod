import Foundation
import TodCore

/// Takes over what the Mac app stored under its former bundle ID, the first time it starts under the new one:
/// its settings (with the chosen folder) and its index (with the version history, which is nowhere else).
///
/// Everything is copied, so the old data stays as it was. The iPhone app can't do this: it doesn't get to see another
/// app's data.
public enum FormerAppData {
    /// Call before anything reads the settings or opens the index. Does nothing if this app has an index already.
    ///
    /// Spotlight's and the reminders' bookkeeping stay behind. They describe what the former app put there, and are
    /// made again.
    ///
    /// - Parameters:
    ///   - support: `~/Library/Application Support`, where each app has a folder named after its bundle ID.
    ///   - settings: the settings stored for a bundle ID.
    ///   - set: stores one of this app's settings.
    public static func takeOver(
        support: URL, bundleID: String, files: FileManager = .default,
        settings: (String) -> [String: Any] = { UserDefaults.standard.persistentDomain(forName: $0) ?? [:] },
        set: (String, Any) -> Void = { UserDefaults.standard.set($1, forKey: $0) }
    ) throws {
        guard let formerID = FormerName.bundleID(of: bundleID) else { return }
        let old = support.appending(path: "\(formerID)/Database", directoryHint: .isDirectory)
        let new = support.appending(path: "\(bundleID)/Database", directoryHint: .isDirectory)
        guard files.fileExists(atPath: old.path(percentEncoded: false)), !files.fileExists(atPath: new.path(percentEncoded: false)) else { return }

        let current = settings(bundleID)
        for (key, value) in settings(formerID) where current[key] == nil { set(key, value) }
        // Last and in one step, as its presence is what says that all of this was done.
        let staging = new.deletingLastPathComponent().appending(path: "Database-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try files.copyItem(at: old, to: staging)
            try files.moveItem(at: staging, to: new)
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
    }
}
