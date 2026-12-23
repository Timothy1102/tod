import Foundation
import TodCore

/// What the sync engine knows about the last version of a record it synced.
public struct SyncState: Sendable, Hashable {
    /// Hash of the file bytes last written or read.
    public var hash: String?
    /// That version, parsed: the common ancestor for three-way merges.
    public var snapshot: RecordFile?
    /// Modification date + size of the file at that point, to skip unchanged files on rescan.
    public var stamp: FileStamp?

    public init(hash: String? = nil, snapshot: RecordFile? = nil, stamp: FileStamp? = nil) {
        self.hash = hash
        self.snapshot = snapshot
        self.stamp = stamp
    }

    public static let neverSynced = SyncState()
}

/// A record in the local index, as the sync engine sees it.
public struct StoredRecord: Sendable, Hashable {
    public var path: RecordPath
    public var content: RecordFile
    /// Edited locally since the last successful write.
    public var isDirty: Bool
    public var sync: SyncState

    public init(path: RecordPath, content: RecordFile, isDirty: Bool, sync: SyncState) {
        self.path = path
        self.content = content
        self.isDirty = isDirty
        self.sync = sync
    }
}

public enum VersionReason: String, Sendable, Codable {
    /// Lost a conflict; kept so nothing is silently discarded.
    case conflict
    /// Periodic snapshot (version history).
    case snapshot
    /// What the record held just before an older version was restored over it.
    case restore
}

/// The local index from the sync engine's point of view. Implemented by the SwiftData
/// index in the app and by `InMemoryRecordStore` in tests.
///
/// Methods that change content are compare-and-set, so an edit that lands while the
/// engine is busy with the file system is never overwritten.
public protocol LocalRecordStore: Sendable {
    func dirtyRecords() async throws -> [StoredRecord]
    /// Hash and stamp of every record. `snapshot` may be left out (it is large): get it from `record(_:)`.
    func syncStates() async throws -> [RecordPath: SyncState]
    func record(_ path: RecordPath) async throws -> StoredRecord?

    /// If the record's content still equals `expected`: set it to `content`, mark it clean
    /// and store `sync`; return true. Otherwise change nothing and return false.
    func commitWrite(_ path: RecordPath, expected: RecordFile, content: RecordFile, sync: SyncState) async throws -> Bool

    /// Insert or replace with content read from the folder, unless the record is dirty
    /// (returns false; the next pass will merge).
    func applyRemote(_ path: RecordPath, content: RecordFile, sync: SyncState) async throws -> Bool

    /// `applyRemote` for several records at once. Returns those that were applied.
    func applyRemote(_ changes: [RemoteChange]) async throws -> [RecordPath]

    func updateSyncState(_ path: RecordPath, _ sync: SyncState) async throws

    /// Removes a clean record (its file is gone). Returns false, changing nothing, if it is dirty.
    func removeIfClean(_ path: RecordPath) async throws -> Bool

    /// Clean records whose `deleted` tombstone is older than `date`.
    func tombstones(olderThan date: Date) async throws -> [RecordPath]

    /// The files in `attachments/` a record links to, now or in an earlier version, as far as they can be read.
    func attachments(of path: RecordPath) async throws -> Set<String>

    /// Which of the files no record mentions, now or in an earlier version.
    func unusedAttachments(among names: Set<String>) async throws -> UnusedAttachments

    /// Version history (local only, not synced).
    func saveVersion(_ path: RecordPath, content: RecordFile, reason: VersionReason, date: Date) async throws
}

/// The answer to whether attachments are still used. Those in neither set are.
public struct UnusedAttachments: Sendable, Equatable {
    /// Nothing mentions them, so they can go.
    public var unused: Set<String>
    /// Nothing that can be read mentions them, but there is a locked note that can't be.
    public var undecided: Set<String>

    /// - Parameters:
    ///   - unmentioned: the files that nothing readable mentions.
    ///   - allRead: whether every locked note could be read. If not, the files of notes have to wait. The pictures of
    ///     todos don't: a locked note has encrypted files of its own, so it could only mention one of these if someone
    ///     typed the link, and they would otherwise stay until the password is entered, which may be never.
    public init(unmentioned: Set<String>, allRead: Bool) {
        unused = allRead ? unmentioned : unmentioned.filter(AttachmentPath.isOfTodo)
        undecided = unmentioned.subtracting(unused)
    }
}

/// A record read from the folder, to put into the index.
public struct RemoteChange: Sendable, Hashable {
    public var path: RecordPath
    public var content: RecordFile
    public var sync: SyncState

    public init(path: RecordPath, content: RecordFile, sync: SyncState) {
        self.path = path
        self.content = content
        self.sync = sync
    }
}

extension LocalRecordStore {
    public func applyRemote(_ changes: [RemoteChange]) async throws -> [RecordPath] {
        var applied: [RecordPath] = []
        for c in changes where try await applyRemote(c.path, content: c.content, sync: c.sync) { applied.append(c.path) }
        return applied
    }
}

/// A simple store, used by tests and as a reference implementation of the contract.
public actor InMemoryRecordStore: LocalRecordStore {
    public struct Version: Sendable, Hashable {
        public var path: RecordPath
        public var content: RecordFile
        public var reason: VersionReason
        public var date: Date
    }

    private var records: [RecordPath: StoredRecord] = [:]
    public private(set) var versions: [Version] = []

    public init() {}

    // MARK: Local edits (what the UI would do)

    /// Creates or replaces a record's content and marks it dirty.
    public func put(_ path: RecordPath, _ content: RecordFile) {
        var r = records[path] ?? StoredRecord(path: path, content: content, isDirty: true, sync: .neverSynced)
        r.content = content
        r.isDirty = true
        records[path] = r
    }

    public func put<R: TodRecord>(_ record: R) {
        put(record.path, record.file)
    }

    public func content(_ path: RecordPath) -> RecordFile? { records[path]?.content }

    public func get<R: TodRecord>(_ type: R.Type, _ id: String) -> R? {
        records[RecordPath(R.kind, id)].map { R(file: $0.content, fallbackID: id) }
    }

    public var allPaths: [RecordPath] { records.keys.sorted() }
    public var allRecords: [StoredRecord] { records.values.sorted { $0.path < $1.path } }

    /// Forget everything (simulates deleting the local index).
    public func reset() {
        records = [:]
    }

    // MARK: LocalRecordStore

    public func dirtyRecords() -> [StoredRecord] {
        records.values.filter(\.isDirty).sorted { $0.path < $1.path }
    }

    public func syncStates() -> [RecordPath: SyncState] {
        records.mapValues(\.sync)
    }

    public func record(_ path: RecordPath) -> StoredRecord? { records[path] }

    public func commitWrite(_ path: RecordPath, expected: RecordFile, content: RecordFile, sync: SyncState) -> Bool {
        guard var r = records[path], r.content == expected else { return false }
        r.content = content
        r.isDirty = false
        r.sync = sync
        records[path] = r
        return true
    }

    public func applyRemote(_ path: RecordPath, content: RecordFile, sync: SyncState) -> Bool {
        if let r = records[path], r.isDirty { return false }
        records[path] = StoredRecord(path: path, content: content, isDirty: false, sync: sync)
        return true
    }

    public func updateSyncState(_ path: RecordPath, _ sync: SyncState) {
        records[path]?.sync = sync
    }

    public func removeIfClean(_ path: RecordPath) -> Bool {
        guard let r = records[path] else { return true }
        guard !r.isDirty else { return false }
        records[path] = nil
        return true
    }

    public func tombstones(olderThan date: Date) -> [RecordPath] {
        records.values.filter { r in
            guard !r.isDirty, let d = r.content.deleted else { return false }
            return d < date
        }.map(\.path).sorted()
    }

    public func attachments(of path: RecordPath) -> Set<String> {
        contents(of: path).reduce(into: []) { $0.formUnion(AttachmentPath.referenced(in: $1)) }
    }

    public func unusedAttachments(among names: Set<String>) -> UnusedAttachments {
        var left = names, allRead = true
        for path in records.keys {
            for file in contents(of: path) {
                if LockedText.isLocked(file.body) { allRead = false }
                left.subtract(AttachmentPath.mentioned(left, in: RecordCodec.encodeString(file, kind: path.kind)))
            }
        }
        return UnusedAttachments(unmentioned: left, allRead: allRead)
    }

    private func contents(of path: RecordPath) -> [RecordFile] {
        (records[path].map { [$0.content] } ?? []) + versions.filter { $0.path == path }.map(\.content)
    }

    public func saveVersion(_ path: RecordPath, content: RecordFile, reason: VersionReason, date: Date) {
        versions.append(Version(path: path, content: content, reason: reason, date: date))
    }
}
