import Foundation

/// A dated remark on a todo, kept in the todo's own file so it syncs, exports and backs up with it.
public struct TodoComment: Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var created: Date
    /// When the text was last changed; nil if it never was.
    public var edited: Date?
    /// Keys this version doesn't know, kept as they are.
    var extra = FMMap()

    public init(id: String = newRecordID(), text: String, now: Date = .now) {
        self.id = id
        self.text = text
        created = Timestamp.truncated(now)
    }

    /// Tolerant: a plain text item written by hand is a comment too. Nil when there is no text.
    init?(_ v: FMValue) {
        let map = v.mapValue ?? FMMap()
        let r = FieldReader(fm: map)
        guard let text = r.string("text") ?? v.scalarText, !text.isEmpty else { return nil }
        self.text = text
        created = r.timestamp("created") ?? Date(timeIntervalSince1970: 0)
        edited = r.timestamp("edited")
        // Without an ID, one made from the content: the same on every read and every device.
        id = r.nonEmptyString("id") ?? String(ContentHash.of(Data("\(Timestamp.format(created)) \(text)".utf8)).prefix(16))
        extra = map.removing(["id", "created", "edited", "text"])
    }

    var value: FMValue {
        var w = FieldWriter()
        w.set("id", id)
        w.set("created", timestamp: created)
        if let edited { w.set("edited", timestamp: edited) }
        w.set("text", text)
        return .map(w.finish(extra: extra))
    }

    static func list(_ v: FMValue?) -> [TodoComment] { v?.arrayValue?.compactMap(TodoComment.init) ?? [] }

    /// Three-way merge by comment, so comments added on two devices are all kept.
    ///
    /// A comment deleted on one side and edited on the other stays. `conflict` is set when both sides
    /// edited the same comment differently: then the newer record's text is taken.
    static func merge(base: FMValue?, local: FMValue?, remote: FMValue?, localIsNewer: Bool) -> (value: FMValue?, conflict: Bool) {
        func byID(_ v: FMValue?) -> [String: TodoComment] {
            Dictionary(list(v).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        }
        let base = byID(base), local = byID(local), remote = byID(remote)
        var conflict = false
        var merged: [TodoComment] = []
        for id in Set(local.keys).union(remote.keys) {
            let b = base[id], l = local[id], r = remote[id]
            let kept: TodoComment?
            if l == r || r == b {
                kept = l
            } else if l == b {
                kept = r
            } else if let l, let r {
                conflict = true
                kept = localIsNewer ? l : r
            } else {
                kept = l ?? r
            }
            if let kept { merged.append(kept) }
        }
        merged.sort { ($0.created, $0.id) < ($1.created, $1.id) }
        return (merged.isEmpty ? nil : .array(merged.map(\.value)), conflict)
    }
}

extension Todo {
    /// Adds a comment at the end. Does nothing when the text is blank.
    public mutating func addComment(_ text: String, now: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        comments.append(TodoComment(text: text, now: now))
    }

    /// Changes a comment's text. Blank text leaves it as it is: deleting is its own action.
    public mutating func editComment(_ id: String, text: String, now: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let i = comments.firstIndex(where: { $0.id == id }), comments[i].text != text else { return }
        comments[i].text = text
        comments[i].edited = Timestamp.truncated(now)
    }

    public mutating func removeComment(_ id: String) {
        comments.removeAll { $0.id == id }
    }
}
