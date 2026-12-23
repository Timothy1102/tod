import Foundation
import NotebookCore
import NotebookSync
import SwiftData

// Version history: local only, never synced (PLAN.md 7.2).
//
// Three kinds of version are kept:
// - conflict: the side that lost a three-way merge, so nothing is silently discarded;
// - snapshot: a note as it was before an editing session (at most one per `snapshotInterval`);
// - restore: what a record held just before an older version was restored over it.
//
// Versions survive `eraseIndex()` (they are not rebuildable from the folder) and are deleted
// when their record is removed for good.

/// One saved version of a record.
public struct VersionInfo: Identifiable, Sendable {
    public let id: PersistentIdentifier
    public let path: RecordPath
    /// When the version was saved here.
    public let savedAt: Date
    public let reason: VersionReason
    public let content: RecordFile
    /// For conflicts: the user has seen (or dismissed) it.
    public let seen: Bool

    /// When the version's content was last edited (falls back to `savedAt`).
    public var edited: Date { content.updated ?? savedAt }
}

extension IndexStore {
    /// A note gets at most one automatic snapshot per this interval (the version before an editing session).
    public static let snapshotInterval: TimeInterval = 10 * 60
    /// Automatic snapshots kept per note; conflict and restore versions are always kept.
    public static let maxSnapshots = 50

    /// Versions of a record, newest content first.
    public func history(of path: RecordPath) throws -> [VersionInfo] {
        let key = RecordEntry.key(path)
        let d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key })
        return try context.fetch(d).compactMap { v in
            guard let file = try? RecordCodec.decode(v.content, kind: path.kind) else { return nil }
            return VersionInfo(id: v.persistentModelID, path: path, savedAt: v.date,
                               reason: VersionReason(rawValue: v.reasonRaw) ?? .snapshot, content: file, seen: v.seen)
        }
        .sorted { $0.edited != $1.edited ? $0.edited > $1.edited : $0.savedAt > $1.savedAt }
    }

    /// `history` with the text of locked notes readable, once the password was entered.
    public func readableHistory(of path: RecordPath) throws -> [VersionInfo] {
        try history(of: path).map {
            VersionInfo(id: $0.id, path: $0.path, savedAt: $0.savedAt, reason: $0.reason, content: readable($0.content), seen: $0.seen)
        }
    }

    /// Records ("note/<id>", "todo/<id>", …) with a conflict version the user has not looked at yet.
    public func unseenConflictKeys() throws -> Set<String> {
        let conflict = VersionReason.conflict.rawValue
        let d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.reasonRaw == conflict && !$0.seen })
        return Set(try context.fetch(d).map(\.key))
    }

    /// Clears the conflict badge of a record.
    public func markConflictsSeen(_ path: RecordPath) throws {
        let key = RecordEntry.key(path)
        let conflict = VersionReason.conflict.rawValue
        let d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key && $0.reasonRaw == conflict && !$0.seen })
        let unseen = try context.fetch(d)
        guard !unseen.isEmpty else { return }
        for v in unseen { v.seen = true }
        try context.save()
    }

    /// Puts an older version back. What the record holds now is kept as a "restore" version first,
    /// so a restore can itself be undone from the history.
    ///
    /// Notes get their title and text back (folder, tags, pin stay as they are now); other records get
    /// every field back. Identity and bookkeeping (`id`, `created`, `deleted`) never change.
    public func restoreVersion(_ id: PersistentIdentifier, now: Date = .now) throws {
        guard let v = try fetchVersion(id), let path = Self.path(forKey: v.key),
              let e = try entry(path) else { return }
        let old = try RecordCodec.decode(v.content, kind: path.kind)
        let current = try RecordCodec.decode(e.content, kind: path.kind)

        var restored: RecordFile
        if path.kind == .note {
            restored = current
            restored["title"] = old["title"] ?? .string("")
            restored.body = try body(of: old, asLockedAs: current, noteID: path.id)
        } else {
            restored = old
            for key in ["id", "type", "created", "deleted"] {
                restored[key] = current[key]  // nil removes the key
            }
        }
        guard restored != current else { return }
        context.insert(RecordVersion(key: v.key, date: now, reason: VersionReason.restore.rawValue, content: e.content))
        try saveFile(path, restored, now: now)
    }

    /// Forgets every version of a record (when it is removed for good).
    public func deleteHistory(of path: RecordPath) throws {
        let key = RecordEntry.key(path)
        try context.delete(model: RecordVersion.self, where: #Predicate { $0.key == key })
        try context.save()
    }

    // MARK: Internals

    /// The text of an older version, encrypted or not as the note is now: restoring never locks or opens it.
    private func body(of old: RecordFile, asLockedAs current: RecordFile, noteID: String) throws -> String {
        guard LockedText.isLocked(old.body) != LockedText.isLocked(current.body) else { return old.body }
        if let id = LockedText.keyID(of: current.body) {
            guard let key = vault.keys[id] else { throw NoteLockError.locked }
            return try vault.seal(old.body, of: noteID, with: key)
        }
        let text = readable(old).body
        guard !LockedText.isLocked(text) else { throw NoteLockError.locked }
        return text
    }

    /// Before a note's title or text changes, keeps what it was, unless a version was kept recently.
    func snapshotIfDue(_ path: RecordPath, old: Data, new: RecordFile, now: Date) throws {
        guard path.kind == .note, let before = try? RecordCodec.decode(old, kind: .note) else { return }
        guard before.body != new.body || before["title"] != new["title"] else { return }
        // Locked just now, here or on another device: the readable text is not to be kept.
        guard LockedText.isLocked(before.body) == LockedText.isLocked(new.body) else { return }
        // An empty new note has nothing worth keeping.
        guard !before.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let key = RecordEntry.key(path)
        var latest = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        latest.fetchLimit = 1
        if let last = try context.fetch(latest).first, now.timeIntervalSince(last.date) < Self.snapshotInterval { return }
        context.insert(RecordVersion(key: key, date: now, reason: VersionReason.snapshot.rawValue, content: old))
        try pruneSnapshots(key: key)
    }

    private func pruneSnapshots(key: String) throws {
        let snapshot = VersionReason.snapshot.rawValue
        let d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key && $0.reasonRaw == snapshot })
        // Sorted here, not with fetchOffset: an offset is not applied to unsaved inserts.
        let all = try context.fetch(d).sorted { $0.date > $1.date }
        for old in all.dropFirst(Self.maxSnapshots) { context.delete(old) }
    }

    private func fetchVersion(_ id: PersistentIdentifier) throws -> RecordVersion? {
        var d = FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.persistentModelID == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    static func path(forKey key: String) -> RecordPath? {
        let parts = key.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let kind = RecordKind(rawValue: String(parts[0])) else { return nil }
        return RecordPath(kind, String(parts[1]))
    }

    /// Saves raw file content as a local edit of the right record type.
    func saveFile(_ path: RecordPath, _ file: RecordFile, now: Date) throws {
        switch path.kind {
        case .note: try save(Note(file: file, fallbackID: path.id), now: now)
        case .todo: try save(Todo(file: file, fallbackID: path.id), now: now)
        case .project: try save(Project(file: file, fallbackID: path.id), now: now)
        case .folder: try save(Folder(file: file, fallbackID: path.id), now: now)
        case .area: try save(Area(file: file, fallbackID: path.id), now: now)
        case .filter: try save(SavedFilter(file: file, fallbackID: path.id), now: now)
        case .section: try save(BoardSection(file: file, fallbackID: path.id), now: now)
        case .settings: try save(NotebookSettings(file: file, fallbackID: path.id), now: now)
        case .key: try save(NoteKey(file: file, fallbackID: path.id), now: now)
        }
    }
}
