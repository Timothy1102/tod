import Foundation
import TodCore
import TodSync
import SwiftData

/// The SwiftData index: what the UI reads and writes, and the sync engine's local store.
///
/// Main-actor isolated, so UI edits and sync updates are serialized on one context and the
/// compare-and-set rules of `LocalRecordStore` hold without locking. The engine does its file
/// I/O on its own actor and only hops here for short index updates.
@MainActor
public final class IndexStore: LocalRecordStore {
    public static let schema = Schema([
        RecordEntry.self, RecordVersion.self, NoteItem.self, TodoItem.self,
        ProjectItem.self, FolderItem.self, AreaItem.self, FilterItem.self, BoardSectionItem.self,
    ])

    public let container: ModelContainer
    /// What opens locked notes, once the password was entered (NoteLocking.swift).
    public let vault = NoteVault()
    public var context: ModelContext { container.mainContext }

    /// Called after every local edit (the app debounces a sync from it).
    public var onLocalChange: (@MainActor () -> Void)?
    /// Set while a linked line or todo is being updated, so that update doesn't echo back.
    var isUpdatingLinkedLines = false
    /// Set while a project is being closed: its repeating todos end with it.
    var isClosingProject = false
    /// Removes what locked notes said before from the disk (ErasingOldText.swift).
    var erasing: Task<Void, Never>?

    public init(container: ModelContainer) {
        self.container = container
    }

    /// `name` separates the debug index from the real one (section 7.5 of the plan).
    ///
    /// - Parameter folder: where the database files go; nil is the system's usual place.
    public static func makeContainer(name: String = "Index", inMemory: Bool = false, folder: URL? = nil) throws -> ModelContainer {
        let config = if inMemory {
            ModelConfiguration(name, schema: schema, isStoredInMemoryOnly: true)
        } else if let folder {
            ModelConfiguration(name, schema: schema, url: folder.appending(path: "\(name).store"), allowsSave: true)
        } else {
            ModelConfiguration(name, schema: schema, allowsSave: true)
        }
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Moves the database files called `name` from one folder to another, before they are opened.
    ///
    /// They are copied beside their new place first and put there in one step, so being interrupted leaves
    /// either the old files or the new ones, never half of each. Does nothing if there is nothing to move.
    public static func moveDatabase(name: String, from old: URL, to new: URL, files: FileManager = .default) throws {
        let store = "\(name).store"
        guard !files.fileExists(atPath: new.path(percentEncoded: false)),
              files.fileExists(atPath: old.appending(path: store).path(percentEncoded: false)) else { return }
        let parts = [store, store + "-wal", store + "-shm"].map { old.appending(path: $0) }
            .filter { files.fileExists(atPath: $0.path(percentEncoded: false)) }
        let parent = new.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: "\(new.lastPathComponent)-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            for part in parts { try files.copyItem(at: part, to: staging.appending(path: part.lastPathComponent)) }
            try files.moveItem(at: staging, to: new)
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
        for part in parts { try? files.removeItem(at: part) }
    }

    /// Forgets the older part of SwiftData's log of changes. It is there for apps that read it. This one doesn't, and
    /// nothing else ever shortens it: it had grown to a quarter of the database in two days.
    ///
    /// Call it off the main actor.
    public nonisolated static func trimChangeLog(of container: ModelContainer, before date: Date) throws {
        try ModelContext(container).deleteHistory(HistoryDescriptor<DefaultHistoryTransaction>(predicate: #Predicate { $0.timestamp < date }))
    }

    // MARK: - UI-facing API

    /// Saves a record edited in the UI: stamps `updated`, marks it dirty, refreshes projections.
    public func save<R: TodRecord>(_ record: R, now: Date = .now) throws {
        var r = record
        r.touch(now)
        let data = r.encoded()
        let entry: RecordEntry
        var before: Todo?
        if let existing = try self.entry(r.path) {
            if r is Todo { before = try? Todo.decode(existing.content, fallbackID: r.id) }
            try snapshotIfDue(r.path, old: existing.content, new: r.file, now: now)
            entry = existing
        } else {
            entry = RecordEntry(path: r.path, content: data)
            context.insert(entry)
        }
        willReplace(entry.content, with: r.file, kind: r.path.kind)
        entry.content = data
        entry.isDirty = true
        entry.deletedAt = r.deleted
        try project(r.path, r.file)
        try context.save()
        // A checklist line and the todo made from it follow each other (Linking.swift).
        try keepLinkedLinesInStep(after: r, now: now)
        // Completing a repeating todo makes its next occurrence (Repeating.swift).
        if let before, let todo = r as? Todo { try continueSeries(before: before, after: todo, now: now) }
        onLocalChange?()
    }

    public func record<R: TodRecord>(_ type: R.Type, id: String) throws -> R? {
        guard let e = try entry(RecordPath(R.kind, id)) else { return nil }
        return try R.decode(e.content, fallbackID: id)
    }

    /// Moves a record to the trash (a tombstone; physically removed after 30 days).
    public func trash<R: TodRecord>(_ type: R.Type, id: String, now: Date = .now) throws {
        guard var r = try record(type, id: id) else { return }
        r.deleted = Timestamp.truncated(now)
        try save(r, now: now)
    }

    public func restore<R: TodRecord>(_ type: R.Type, id: String, now: Date = .now) throws {
        guard var r = try record(type, id: id) else { return }
        r.deleted = nil
        try save(r, now: now)
    }

    public func versions(of path: RecordPath) throws -> [(date: Date, reason: VersionReason, content: RecordFile)] {
        let key = RecordEntry.key(path)
        let d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        return try context.fetch(d).compactMap { v in
            guard let file = try? RecordCodec.decode(v.content, kind: path.kind) else { return nil }
            return (v.date, VersionReason(rawValue: v.reasonRaw) ?? .snapshot, file)
        }
    }

    public var dirtyCount: Int {
        (try? context.fetchCount(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.isDirty }))) ?? 0
    }

    /// Bump when what the `*Item` projections derive changes (plain text, previews, …), so existing
    /// indexes recompute them once instead of keeping values made by older code.
    public static let projectionVersion = 10

    /// Recomputes every projection if they were made by an older `projectionVersion`. Returns whether it did.
    @discardableResult
    public func reprojectIfNeeded(defaults: UserDefaults = .standard, key: String) throws -> Bool {
        guard defaults.integer(forKey: key) < Self.projectionVersion else { return false }
        for e in try context.fetch(FetchDescriptor<RecordEntry>()) {
            guard let file = try? RecordCodec.decode(e.content, kind: e.path.kind) else { continue }
            try project(e.path, file)
        }
        try context.save()
        defaults.set(Self.projectionVersion, forKey: key)
        return true
    }

    /// Deletes everything; the next sync rebuilds the index from the folder.
    public func eraseIndex() throws {
        // Object by object, so open lists (`@Query`) see the change; a batch delete would not reach them.
        try context.fetch(FetchDescriptor<RecordEntry>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<NoteItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TodoItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<ProjectItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<FolderItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<AreaItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<FilterItem>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<BoardSectionItem>()).forEach(context.delete)
        try context.save()
    }

    // MARK: - LocalRecordStore

    public func dirtyRecords() throws -> [StoredRecord] {
        try context.fetch(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.isDirty })).compactMap(stored)
    }

    public func syncStates() throws -> [RecordPath: SyncState] {
        var out: [RecordPath: SyncState] = [:]
        // Runs on the main actor every pass, over every record: only the columns it needs, and no parsing
        // of snapshots (a second of stall with thousands of notes).
        var d = FetchDescriptor<RecordEntry>()
        d.propertiesToFetch = [\.kindRaw, \.recordID, \.syncedHash, \.stampModified, \.stampSize]
        for e in try context.fetch(d) {
            out[e.path] = SyncState(hash: e.syncedHash, stamp: stamp(e))
        }
        return out
    }

    public func record(_ path: RecordPath) throws -> StoredRecord? {
        try entry(path).flatMap(stored)
    }

    public func commitWrite(_ path: RecordPath, expected: RecordFile, content: RecordFile, sync: SyncState) throws -> Bool {
        guard let e = try entry(path),
              let current = try? RecordCodec.decode(e.content, kind: path.kind),
              current == expected else { return false }
        if content != current {
            willReplace(e.content, with: content, kind: path.kind)
            e.content = RecordCodec.encode(content, kind: path.kind)
            e.deletedAt = content.deleted
            try project(path, content)
        }
        e.isDirty = false
        setSyncState(e, sync)
        try context.save()
        return true
    }

    public func applyRemote(_ path: RecordPath, content: RecordFile, sync: SyncState) throws -> Bool {
        let applied = try stageRemote(path, content: content, sync: sync)
        if applied { try context.save() }
        return applied
    }

    /// One database save for the whole batch: a first sync reads thousands of files.
    public func applyRemote(_ changes: [RemoteChange]) throws -> [RecordPath] {
        var applied: [RecordPath] = []
        for c in changes where try stageRemote(c.path, content: c.content, sync: c.sync) { applied.append(c.path) }
        if !applied.isEmpty { try context.save() }
        return applied
    }

    private func stageRemote(_ path: RecordPath, content: RecordFile, sync: SyncState) throws -> Bool {
        let e: RecordEntry
        if let existing = try entry(path) {
            if existing.isDirty { return false }
            try snapshotIfDue(path, old: existing.content, new: content, now: .now)
            e = existing
        } else {
            e = RecordEntry(path: path, content: Data())
            context.insert(e)
        }
        willReplace(e.content, with: content, kind: path.kind)
        e.content = RecordCodec.encode(content, kind: path.kind)
        e.deletedAt = content.deleted
        e.isDirty = false
        setSyncState(e, sync)
        try project(path, content)
        return true
    }

    public func updateSyncState(_ path: RecordPath, _ sync: SyncState) throws {
        guard let e = try entry(path) else { return }
        setSyncState(e, sync)
        try context.save()
    }

    public func removeIfClean(_ path: RecordPath) throws -> Bool {
        guard let e = try entry(path) else { return true }
        if e.isDirty { return false }
        context.delete(e)
        try removeProjection(path)
        try context.save()
        return true
    }

    public func tombstones(olderThan date: Date) throws -> [RecordPath] {
        let d = FetchDescriptor<RecordEntry>(predicate: #Predicate { e in
            e.isDirty == false && e.deletedAt != nil && e.deletedAt! < date
        })
        return try context.fetch(d).map(\.path)
    }

    public func saveVersion(_ path: RecordPath, content: RecordFile, reason: VersionReason, date: Date) throws {
        context.insert(RecordVersion(key: RecordEntry.key(path), date: date, reason: reason.rawValue,
                                     content: RecordCodec.encode(content, kind: path.kind)))
        try context.save()
    }

    // MARK: - Helpers

    func entry(_ path: RecordPath) throws -> RecordEntry? {
        let key = RecordEntry.key(path)
        var d = FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func stored(_ e: RecordEntry) -> StoredRecord? {
        guard let content = try? RecordCodec.decode(e.content, kind: e.path.kind) else { return nil }
        return StoredRecord(path: e.path, content: content, isDirty: e.isDirty, sync: syncState(e))
    }

    private func syncState(_ e: RecordEntry) -> SyncState {
        SyncState(
            hash: e.syncedHash,
            snapshot: e.syncedSnapshot.flatMap { try? RecordCodec.decode($0, kind: e.path.kind) },
            stamp: stamp(e)
        )
    }

    private func stamp(_ e: RecordEntry) -> FileStamp? {
        e.stampModified.map { FileStamp(modified: $0, size: e.stampSize ?? 0) }
    }

    private func setSyncState(_ e: RecordEntry, _ s: SyncState) {
        if let snapshot = s.snapshot { willReplace(e.syncedSnapshot, with: snapshot, kind: e.path.kind) }
        e.syncedHash = s.hash
        e.syncedSnapshot = s.snapshot.map { RecordCodec.encode($0, kind: e.path.kind) }
        e.stampModified = s.stamp?.modified
        e.stampSize = s.stamp?.size
    }

    /// Rewrites the query projection for one record.
    private func project(_ path: RecordPath, _ file: RecordFile) throws {
        let id = path.id
        switch path.kind {
        case .note:
            let r = Note(file: file, fallbackID: id)
            if let item = try fetchOne(NoteItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(NoteItem(r)) }
        case .todo:
            let r = Todo(file: file, fallbackID: id)
            if let item = try fetchOne(TodoItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(TodoItem(r)) }
        case .project:
            let r = Project(file: file, fallbackID: id)
            if let item = try fetchOne(ProjectItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(ProjectItem(r)) }
        case .folder:
            let r = Folder(file: file, fallbackID: id)
            if let item = try fetchOne(FolderItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(FolderItem(r)) }
        case .area:
            let r = Area(file: file, fallbackID: id)
            if let item = try fetchOne(AreaItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(AreaItem(r)) }
        case .filter:
            let r = SavedFilter(file: file, fallbackID: id)
            if let item = try fetchOne(FilterItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(FilterItem(r)) }
        case .section:
            let r = BoardSection(file: file, fallbackID: id)
            if let item = try fetchOne(BoardSectionItem.self, #Predicate { $0.recordID == id }) { item.update(r) } else { context.insert(BoardSectionItem(r)) }
        case .settings, .key:
            break // Read as a record; nothing lists it.
        }
    }

    /// Deletes the projection object by object: a batch `delete(model:where:)` is not seen by `@Query`,
    /// so open lists would keep showing a record that is gone.
    private func removeProjection(_ path: RecordPath) throws {
        let id = path.id
        switch path.kind {
        case .note: try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .todo: try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .project: try context.fetch(FetchDescriptor<ProjectItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .folder: try context.fetch(FetchDescriptor<FolderItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .area: try context.fetch(FetchDescriptor<AreaItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .filter: try context.fetch(FetchDescriptor<FilterItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .section: try context.fetch(FetchDescriptor<BoardSectionItem>(predicate: #Predicate { $0.recordID == id })).forEach(context.delete)
        case .settings, .key: break
        }
    }

    private func fetchOne<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>) throws -> T? {
        var d = FetchDescriptor<T>(predicate: predicate)
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}
