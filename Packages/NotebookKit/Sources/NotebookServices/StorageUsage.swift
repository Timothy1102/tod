import Foundation
import NotebookCore

/// How much room everything the app stores takes, in bytes: the sync folder, and what it keeps on this device only.
public struct StorageUsage: Codable, Hashable, Sendable {
    // In the sync folder.
    public var notes: Int64 = 0
    public var todos: Int64 = 0
    public var attachments: Int64 = 0
    /// Folders, projects, saved filters, settings, …
    public var other: Int64 = 0
    /// The search index, version history and bookkeeping. Not synced.
    public var onDevice: Int64 = 0
    /// The part of the sync folder that is in iCloud but not downloaded, so it takes no room on this device.
    public var inCloudOnly: Int64 = 0

    public init() {}

    public var folder: Int64 { notes + todos + attachments + other }
    public var total: Int64 { folder + onDevice }

    /// Adds up file sizes; opens no file, so it downloads nothing. Call it off the main thread.
    ///
    /// - Parameter local: files and directories outside the sync folder. One inside another counts once,
    ///   and missing ones are skipped.
    public static func measure(folder: URL?, local: [URL]) -> StorageUsage {
        var out = StorageUsage()
        if let folder {
            for name in names(in: folder) {
                let (size, missing) = size(of: folder.appending(path: name))
                switch name {
                case RecordKind.note.directory: out.notes += size
                case RecordKind.todo.directory: out.todos += size
                case AttachmentPath.directory: out.attachments += size
                default: out.other += size
                }
                out.inCloudOnly += missing
            }
        }
        let paths = Set(local.map { $0.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/") })
        for path in paths where !paths.contains(where: { path.hasPrefix($0 + "/") }) {
            out.onDevice += size(of: URL(filePath: path)).size
        }
        return out
    }

    /// A SwiftData store is several files: the database, its journal, and a directory for large values.
    public static func databaseFiles(_ store: URL) -> [URL] {
        let directory = store.deletingLastPathComponent(), name = store.lastPathComponent
        return [name, name + "-wal", name + "-shm", ".\(store.deletingPathExtension().lastPathComponent)_SUPPORT"].map { directory.appending(path: $0) }
    }

    private static func names(in directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
    }

    /// The size of a file, or of everything in a directory, and how much of it is not downloaded.
    private static func size(of url: URL) -> (size: Int64, inCloudOnly: Int64) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]
        var size: Int64 = 0, missing: Int64 = 0
        func add(_ values: URLResourceValues) {
            guard values.isRegularFile == true else { return }
            let bytes = Int64(values.fileSize ?? 0)
            size += bytes
            if values.ubiquitousItemDownloadingStatus == .notDownloaded { missing += bytes }
        }
        guard let own = try? url.resourceValues(forKeys: keys) else { return (0, 0) }
        guard own.isDirectory == true else {
            add(own)
            return (size, missing)
        }
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in true })
        while let file = files?.nextObject() as? URL {
            autoreleasepool {
                if let values = try? file.resourceValues(forKeys: keys) { add(values) }
            }
        }
        return (size, missing)
    }
}

extension String {
    fileprivate func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
