import Foundation
import TodCore

/// What the engine remembers about a file to skip unchanged ones cheaply on rescan.
public struct FileStamp: Sendable, Hashable, Codable {
    public var modified: Date
    public var size: Int

    public init(modified: Date, size: Int) {
        self.modified = modified
        self.size = size
    }
}

/// One record file as seen in a directory listing.
public struct FolderEntry: Sendable, Hashable {
    public var path: RecordPath
    /// `nil` for files not downloaded yet.
    public var stamp: FileStamp?
    /// `false` for iCloud placeholders: the file exists but its content is not on this device yet.
    /// Never treated as "deleted".
    public var isDownloaded: Bool
    /// iCloud reported conflicting versions (or left a "<id> 2.md" duplicate) for this file.
    public var hasConflicts: Bool

    public init(path: RecordPath, stamp: FileStamp?, isDownloaded: Bool = true, hasConflicts: Bool = false) {
        self.path = path
        self.stamp = stamp
        self.isDownloaded = isDownloaded
        self.hasConflicts = hasConflicts
    }
}

/// The sync folder, as the engine sees it. `LocalFolder` is the real implementation;
/// tests can substitute fakes to simulate iCloud behaviour.
public protocol FolderAccess: Sendable {
    /// Creates the kind directories if missing.
    func ensureDirectories() throws
    func readRootFile(_ name: String) throws -> Data?
    func writeRootFile(_ name: String, data: Data) throws
    func removeRootFile(_ name: String) throws

    func list(_ kind: RecordKind) throws -> [FolderEntry]
    func read(_ path: RecordPath) throws -> (data: Data, stamp: FileStamp)
    @discardableResult
    func write(_ path: RecordPath, data: Data) throws -> FileStamp
    func remove(_ path: RecordPath) throws
    /// Deletes a file in `attachments/`, if it is there, and the directory it was the last one in.
    func removeAttachment(_ name: String) throws

    /// Asks the system to download a placeholder. Returns immediately.
    func requestDownload(_ path: RecordPath)
    /// Contents of the other versions iCloud kept when two devices wrote the same file.
    func conflictVersions(_ path: RecordPath) throws -> [Data]
    /// Marks those versions resolved (after the engine merged them into the file).
    func resolveConflicts(_ path: RecordPath) throws
}
