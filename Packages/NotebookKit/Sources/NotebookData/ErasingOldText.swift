import Foundation
import NotebookCore
import SQLite3
import SwiftData

/// Getting rid of what a note said before it was locked.
///
/// Replacing a value in SQLite does not remove the old one from disk: it stays in the write-ahead log and in
/// freed pages until they happen to be reused. So once a locked version replaced a readable one, the database
/// is written out afresh and the log is emptied.
extension IndexStore {
    /// Notes that a stored text is about to be replaced, and plans the erasing if that locks a note.
    func willReplace(_ old: Data?, with new: RecordFile, kind: RecordKind) {
        guard kind == .note, LockedText.isLocked(new.body), let old,
              let file = try? RecordCodec.decode(old, kind: .note), !LockedText.isLocked(file.body) else { return }
        eraseOldTextSoon()
    }

    /// Shortly after the last change, so locking many notes and syncing them erases once.
    func eraseOldTextSoon() {
        erasing?.cancel()
        erasing = Task { [weak self] in
            // Something else may be reading the database just then; what is left would stay there for long.
            for _ in 0..<5 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, !self.eraseOldText() else { return }
            }
        }
    }

    /// Rewrites the database without its freed pages and empties the log. Returns whether it did.
    ///
    /// Over a connection of its own: SwiftData has no way to ask for this. Both use the system's SQLite, whose
    /// locks keep them apart.
    @discardableResult
    func eraseOldText() -> Bool {
        for config in container.configurations where !config.isStoredInMemoryOnly {
            var db: OpaquePointer?
            defer { sqlite3_close_v2(db) }
            guard sqlite3_open_v2(config.url.path(percentEncoded: false), &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
            sqlite3_busy_timeout(db, 500)
            guard sqlite3_exec(db, "VACUUM", nil, nil, nil) == SQLITE_OK,
                  sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil) == SQLITE_OK else { return false }
        }
        return true
    }
}
