import Foundation

/// Three-way merge of two versions of one record file, using the last synced
/// version as the common ancestor.
///
/// - Front-matter keys merge independently: if only one side changed a key, that change wins;
///   if both changed it differently, the side with the later `updated` wins.
/// - A todo's comments merge one by one, so comments added on both sides are all kept.
/// - The body is one unit: if only one side changed it, take that side; if both did,
///   the newer side wins and the other is returned as `loser` for version history. If only one of them is
///   locked (`LockedText`) that one wins, so an edit made elsewhere never opens a note again.
/// - `updated` becomes the later of the two.
///
/// Ties on `updated` are broken by comparing encoded content, so whichever device
/// performs a merge, the result is the same.
public enum RecordMerge {
    public struct Result: Sendable, Equatable {
        public var merged: RecordFile
        /// The version whose conflicting changes were overruled, if any (for version history).
        public var loser: RecordFile?
        /// Keys (and `"body"`) both sides changed differently.
        public var conflictedKeys: [String]

        public var hadConflict: Bool { !conflictedKeys.isEmpty }
    }

    public static func merge(base: RecordFile?, local: RecordFile, remote: RecordFile, kind: RecordKind) -> Result {
        if local == remote { return Result(merged: local, loser: nil, conflictedKeys: []) }

        let localIsNewer = isNewer(local, than: remote, kind: kind)

        let localIsLocked = LockedText.isLocked(local.body), remoteIsLocked = LockedText.isLocked(remote.body)
        let localBodyWins = kind == .note && localIsLocked != remoteIsLocked ? localIsLocked : localIsNewer

        guard let base else {
            // No ancestor (should be rare: IDs are UUIDs). Whole-record: newer wins.
            let (winner, loser) = localBodyWins ? (local, remote) : (remote, local)
            // Both devices made the same record (a daily note, the next occurrence of a repeating todo):
            // only the moments differ, so nothing is lost.
            if differOnlyInTimestamps(local, remote) { return Result(merged: winner, loser: nil, conflictedKeys: []) }
            return Result(merged: winner, loser: loser, conflictedKeys: ["*"])
        }

        var merged = FMMap()
        var conflicted: [String] = []

        // Keep local key order, then keys only remote has.
        var keys = local.frontMatter.keys
        for k in remote.frontMatter.keys where !keys.contains(k) { keys.append(k) }
        for k in base.frontMatter.keys where !keys.contains(k) { keys.append(k) }

        for k in keys {
            let b = base.frontMatter[k], l = local.frontMatter[k], r = remote.frontMatter[k]
            let value: FMValue?
            if k == "updated" {
                value = laterTimestamp(l, r)
            } else if l == r {
                value = l
            } else if l == b {
                value = r
            } else if r == b {
                value = l
            } else if k == "comments", kind == .todo {
                let comments = TodoComment.merge(base: b, local: l, remote: r, localIsNewer: localIsNewer)
                if comments.conflict { conflicted.append(k) }
                value = comments.value
            } else {
                conflicted.append(k)
                value = localIsNewer ? l : r
            }
            if let value { merged[k] = value }
        }

        let body: String
        var bodyConflict = false
        if local.body == remote.body {
            body = local.body
        } else if local.body == base.body {
            body = remote.body
        } else if remote.body == base.body {
            body = local.body
        } else {
            bodyConflict = true
            conflicted.append("body")
            body = localBodyWins ? local.body : remote.body
        }

        let result = RecordFile(frontMatter: merged, body: body)
        var loser: RecordFile?
        if bodyConflict || !conflicted.isEmpty {
            loser = (bodyConflict ? localBodyWins : localIsNewer) ? remote : local
        }
        return Result(merged: result, loser: loser, conflictedKeys: conflicted)
    }

    private static func differOnlyInTimestamps(_ a: RecordFile, _ b: RecordFile) -> Bool {
        let moments: Set = ["created", "updated"]
        return a.body == b.body && a.frontMatter.removing(moments) == b.frontMatter.removing(moments)
    }

    static func isNewer(_ a: RecordFile, than b: RecordFile, kind: RecordKind) -> Bool {
        let ua = a.updated ?? .distantPast, ub = b.updated ?? .distantPast
        if ua != ub { return ua > ub }
        return RecordCodec.encodeString(a, kind: kind) > RecordCodec.encodeString(b, kind: kind)
    }

    private static func laterTimestamp(_ a: FMValue?, _ b: FMValue?) -> FMValue? {
        let da = a?.stringValue.flatMap(Timestamp.parse), db = b?.stringValue.flatMap(Timestamp.parse)
        switch (da, db) {
        case let (x?, y?): return x >= y ? a : b
        case (_?, nil): return a
        case (nil, _?): return b
        default: return a ?? b
        }
    }
}
