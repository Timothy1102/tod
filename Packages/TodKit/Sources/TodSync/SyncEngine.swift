import Foundation
import TodCore

/// `tod.json` at the root of the sync folder.
public struct TodManifest: Codable, Sendable, Equatable {
    public static let fileName = "tod.json"
    /// What a new folder starts with.
    public static let currentFormat = 1
    /// With locked notes. Versions of the app that don't know them refuse such a folder, instead of showing
    /// (and damaging) the encrypted text.
    public static let lockedNotesFormat = 2
    /// The newest one this version can work with.
    public static let newestFormat = lockedNotesFormat

    public var format: Int
    public var created: String

    public init(format: Int = TodManifest.currentFormat, created: Date = .now) {
        self.format = format
        self.created = Timestamp.format(created)
    }
}

public enum SyncError: Error, Equatable, Sendable {
    /// The folder was written by a newer version of the app.
    case unsupportedFormat(Int)
    /// The index has synced records but the folder has no `tod.json`: probably the
    /// wrong folder or an unavailable one. Refusing rather than deleting everything.
    case manifestMissing
    /// Too many records vanished at once; refusing to delete them from the index.
    case massDeletion(Int)
}

public struct SyncReport: Sendable, Equatable {
    public var written: [RecordPath] = []
    public var applied: [RecordPath] = []
    public var removed: [RecordPath] = []
    public var purged: [RecordPath] = []
    public var conflicts: [RecordPath] = []
    public var pendingDownloads: [RecordPath] = []
    public var failures: [RecordPath: String] = [:]
    /// Files in `attachments/` deleted along with the records that used them.
    public var removedAttachments: [String] = []
    /// Files of records removed for good that could not be checked or deleted yet: to pass to the next `sync`.
    public var uncheckedAttachments: Set<String> = []

    public init() {}

    public var changedLocalIndex: Bool { !applied.isEmpty || !removed.isEmpty || !purged.isEmpty || !conflicts.isEmpty }
}

/// Moves changes between the local index and the sync folder.
///
/// One `sync()` pass:
/// 1. merges versions iCloud reported as conflicting,
/// 2. writes dirty local records (three-way merging when the file changed underneath),
/// 3. reads files that changed on disk,
/// 4. drops records whose files are gone,
/// 5. physically removes tombstones older than the retention period, and any the caller asks to
///    remove now (emptying the trash),
/// 6. deletes the attachments of those records, unless something else uses them.
///
/// Passes are serialized by the actor. Call it after local edits (debounced), when the
/// app becomes active, and when the folder reports changes.
public actor SyncEngine {
    public let folder: any FolderAccess
    public let store: any LocalRecordStore
    public var tombstoneRetention: TimeInterval = 30 * 24 * 3600
    /// A pass that would remove more than this many records (and more than half) throws instead.
    public var massDeletionThreshold = 20
    private let now: @Sendable () -> Date

    public init(folder: any FolderAccess, store: any LocalRecordStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.store = store
        self.now = now
    }

    public func setMassDeletionThreshold(_ n: Int) { massDeletionThreshold = n }

    @discardableResult
    /// - Parameters:
    ///   - allowMassDeletion: the user confirmed that many records really were deleted elsewhere.
    ///   - purging: trashed records to remove for good in this pass, without waiting for the retention
    ///     period. Records that are not in the trash are left alone.
    ///   - checking: attachments an earlier pass left to be checked (`SyncReport.uncheckedAttachments`).
    public func sync(allowMassDeletion: Bool = false, purging: Set<RecordPath> = [], checking: Set<String> = []) async throws -> SyncReport {
        var report = SyncReport()
        var states = try await store.syncStates()
        try await prepareFolder(hasSyncedRecords: states.values.contains { $0.hash != nil })

        // 1. Listing
        var entries: [RecordPath: FolderEntry] = [:]
        for kind in RecordKind.allCases {
            for e in try folder.list(kind) { entries[e.path] = e }
        }

        // 2. iCloud-level conflicts
        for e in entries.values where e.hasConflicts && e.isDownloaded {
            do {
                try await resolveFileConflicts(e.path, base: try await store.record(e.path)?.sync.snapshot, report: &report)
            } catch {
                report.failures[e.path] = "conflict resolution: \(error)"
            }
        }

        // 3. Push dirty records
        var handled = Set<RecordPath>()
        let dirty = try await store.dirtyRecords()
        if dirty.contains(where: { $0.path.kind == .key || ($0.path.kind == .note && LockedText.isLocked($0.content.body)) }) {
            try raiseFormat(to: TodManifest.lockedNotesFormat)
        }
        for rec in dirty {
            handled.insert(rec.path)
            do {
                try await push(rec, entry: entries[rec.path], report: &report)
            } catch {
                report.failures[rec.path] = "write: \(error)"
            }
        }
        if !dirty.isEmpty { states = try await store.syncStates() }

        // 4. Pull changed files, handed to the index in batches
        var changes: [RemoteChange] = []
        for (path, e) in entries.sorted(by: { $0.key < $1.key }) where !handled.contains(path) {
            guard e.isDownloaded else {
                folder.requestDownload(path)
                report.pendingDownloads.append(path)
                continue
            }
            let st = states[path]
            if let st, st.hash != nil, st.stamp != nil, st.stamp == e.stamp { continue }
            do {
                if let change = try await pull(path, known: st) { changes.append(change) }
            } catch {
                report.failures[path] = "read: \(error)"
            }
            if changes.count >= Self.batchSize { await apply(&changes, report: &report) }
        }
        await apply(&changes, report: &report)

        // 5. Files that disappeared
        let missing = states.filter { path, st in
            st.hash != nil && entries[path] == nil && !handled.contains(path)
        }.map(\.key).sorted()
        let syncedCount = states.values.filter { $0.hash != nil }.count
        if !allowMassDeletion, missing.count > massDeletionThreshold, missing.count * 2 > syncedCount {
            throw SyncError.massDeletion(missing.count)
        }
        for path in missing where try await store.removeIfClean(path) {
            report.removed.append(path)
        }

        // 6. Purge old tombstones (and those the user removed for good)
        let cutoff = now().addingTimeInterval(-tombstoneRetention)
        var toPurge = Set(try await store.tombstones(olderThan: cutoff))
        if !purging.isEmpty {
            // Everything in the trash is a tombstone; written in step 3, so clean by now.
            toPurge.formUnion(try await store.tombstones(olderThan: .distantFuture).filter(purging.contains))
        }
        report.uncheckedAttachments = checking
        for path in toPurge.sorted() {
            do {
                let files = try await store.attachments(of: path)
                try folder.remove(path)
                if try await store.removeIfClean(path) {
                    report.purged.append(path)
                    report.uncheckedAttachments.formUnion(files)
                }
            } catch {
                report.failures[path] = "purge: \(error)"
            }
        }

        // 7. Their attachments
        await removeUnusedAttachments(&report)

        return report
    }

    // MARK: - Steps

    /// Another record may use the same file (a copied picture, a repeated todo), so nothing is deleted
    /// unless every record in the folder was read. Otherwise the files wait for a later pass. Those of notes also
    /// wait while a locked note can't be read.
    private func removeUnusedAttachments(_ report: inout SyncReport) async {
        guard !report.uncheckedAttachments.isEmpty, report.pendingDownloads.isEmpty, report.failures.isEmpty,
              let checked = try? await store.unusedAttachments(among: report.uncheckedAttachments) else { return }
        report.uncheckedAttachments = checked.undecided
        for name in checked.unused.sorted() {
            do {
                try folder.removeAttachment(name)
                report.removedAttachments.append(name)
            } catch {
                report.uncheckedAttachments.insert(name)
            }
        }
    }

    private func prepareFolder(hasSyncedRecords: Bool) async throws {
        let current = try folder.readRootFile(TodManifest.fileName), former = try folder.readRootFile(FormerName.manifest)
        func format(_ data: Data?) -> Int { data.flatMap { try? JSONDecoder().decode(TodManifest.self, from: $0) }?.format ?? 0 }
        let newest = max(format(current), format(former))
        if newest > TodManifest.newestFormat { throw SyncError.unsupportedFormat(newest) }
        if current == nil && former == nil {
            if hasSyncedRecords { throw SyncError.manifestMissing }
            try write(TodManifest(created: now()))
        }
        if let former {
            // From before the app's rename. Versions of the app that only know the old name stop syncing without it.
            // The new file comes first: interrupted here, there are two, and the next pass goes on.
            if current == nil || format(former) > format(current) { try folder.writeRootFile(TodManifest.fileName, data: former) }
            try folder.removeRootFile(FormerName.manifest)
        }
        try folder.ensureDirectories()
    }

    /// Before the first record that needs it is written, so that other devices see the number first.
    private func raiseFormat(to format: Int) throws {
        let data = try folder.readRootFile(TodManifest.fileName)
        var manifest = data.flatMap { try? JSONDecoder().decode(TodManifest.self, from: $0) } ?? TodManifest(created: now())
        guard manifest.format < format else { return }
        manifest.format = format
        try write(manifest)
    }

    private func write(_ manifest: TodManifest) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try folder.writeRootFile(TodManifest.fileName, data: try encoder.encode(manifest))
    }

    private func push(_ rec: StoredRecord, entry: FolderEntry?, report: inout SyncReport) async throws {
        let path = rec.path
        if let entry, !entry.isDownloaded {
            // Never overwrite a version we have not seen; merge once it arrives.
            folder.requestDownload(path)
            report.pendingDownloads.append(path)
            return
        }

        let disk = entry != nil ? try folder.read(path) : nil
        let diskHash = disk.map { ContentHash.of($0.data) }

        if disk == nil || diskHash == rec.sync.hash {
            // Plain write: nobody else changed the file since we last synced it.
            let sync = try write(path, rec.content)
            if try await store.commitWrite(path, expected: rec.content, content: rec.content, sync: sync) == false {
                // Edited again meanwhile: the file now holds what we wrote; the newer edit goes next pass.
                try await store.updateSyncState(path, sync)
            }
            report.written.append(path)
            return
        }

        // The file changed on disk and locally: three-way merge.
        let remote = try RecordCodec.decode(disk!.data, kind: path.kind)
        let result = RecordMerge.merge(base: rec.sync.snapshot, local: rec.content, remote: remote, kind: path.kind)
        if let loser = result.loser {
            try await store.saveVersion(path, content: loser, reason: .conflict, date: now())
            report.conflicts.append(path)
        }

        var expected = rec.content
        var merged = result.merged
        for _ in 0..<5 {
            let sync: SyncState
            if merged == remote {
                sync = SyncState(hash: diskHash, snapshot: remote, stamp: disk!.stamp)
            } else {
                sync = try write(path, merged)
                report.written.append(path)
            }
            if try await store.commitWrite(path, expected: expected, content: merged, sync: sync) {
                if merged != rec.content { report.applied.append(path) }
                return
            }
            // A local edit landed during the merge: fold it in on top of what is now on disk.
            guard let current = try await store.record(path) else { return }
            merged = RecordMerge.merge(base: expected, local: current.content, remote: merged, kind: path.kind).merged
            expected = current.content
        }
        // Still racing after several attempts: leave it dirty; the next pass merges again.
    }

    /// Records per index update: few enough that the main actor is only held for a moment.
    private static let batchSize = 25

    private func apply(_ changes: inout [RemoteChange], report: inout SyncReport) async {
        guard !changes.isEmpty else { return }
        do {
            report.applied += try await store.applyRemote(changes)
        } catch {
            for c in changes { report.failures[c.path] = "read: \(error)" }
        }
        changes = []
    }

    /// Reads a file whose stamp changed. Nil if its content is what we last synced.
    private func pull(_ path: RecordPath, known: SyncState?) async throws -> RemoteChange? {
        let (data, stamp) = try folder.read(path)
        let hash = ContentHash.of(data)
        if let known, known.hash == hash {
            if var sync = try await store.record(path)?.sync {
                sync.stamp = stamp
                try await store.updateSyncState(path, sync)
            }
            return nil
        }
        var file = try RecordCodec.decode(data, kind: path.kind)
        let snapshot = file
        // The file name is the identity; a copied file must not claim another record's id.
        if file["id"]?.scalarText != path.id { file["id"] = .string(path.id) }
        return RemoteChange(path: path, content: file, sync: SyncState(hash: hash, snapshot: snapshot, stamp: stamp))
    }

    private func resolveFileConflicts(_ path: RecordPath, base: RecordFile?, report: inout SyncReport) async throws {
        let (data, _) = try folder.read(path)
        let current = try RecordCodec.decode(data, kind: path.kind)
        var merged = current
        for versionData in try folder.conflictVersions(path) {
            guard let other = try? RecordCodec.decode(versionData, kind: path.kind) else { continue }
            let result = RecordMerge.merge(base: base, local: merged, remote: other, kind: path.kind)
            if let loser = result.loser {
                try await store.saveVersion(path, content: loser, reason: .conflict, date: now())
            }
            merged = result.merged
        }
        if merged != current {
            try folder.write(path, data: RecordCodec.encode(merged, kind: path.kind))
        }
        try folder.resolveConflicts(path)
        report.conflicts.append(path)
    }

    /// Writes `content` and returns the resulting sync state.
    private func write(_ path: RecordPath, _ content: RecordFile) throws -> SyncState {
        let data = RecordCodec.encode(content, kind: path.kind)
        let stamp = try folder.write(path, data: data)
        let snapshot = (try? RecordCodec.decode(data, kind: path.kind)) ?? content
        return SyncState(hash: ContentHash.of(data), snapshot: snapshot, stamp: stamp)
    }
}
