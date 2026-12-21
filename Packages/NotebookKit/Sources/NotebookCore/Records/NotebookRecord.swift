import Foundation

/// A typed record that maps to and from a `RecordFile`.
///
/// Every record carries `extra`: front-matter keys it does not know about, kept
/// verbatim so files edited by newer versions or by other tools lose nothing.
public protocol NotebookRecord: Sendable, Hashable, Identifiable where ID == String {
    static var kind: RecordKind { get }
    /// Front-matter keys this type owns, in the order they are written.
    static var knownKeys: [String] { get }

    var id: String { get }
    var created: Date { get set }
    var updated: Date { get set }
    var deleted: Date? { get set }
    var extra: FMMap { get set }

    /// Tolerant decode: missing or malformed fields fall back to defaults.
    /// `id` comes from the file name if the front matter lacks one.
    init(file: RecordFile, fallbackID: String)
    var file: RecordFile { get }
}

extension NotebookRecord {
    public var path: RecordPath { RecordPath(Self.kind, id) }
    public var isDeleted: Bool { deleted != nil }

    public func encoded() -> Data { RecordCodec.encode(file, kind: Self.kind) }

    public static func decode(_ data: Data, fallbackID: String) throws -> Self {
        Self(file: try RecordCodec.decode(data, kind: kind), fallbackID: fallbackID)
    }

    /// Sets `updated` to now (whole seconds, so it round-trips exactly).
    public mutating func touch(_ now: Date = .now) {
        updated = Timestamp.truncated(now)
    }

    static func unknownKeys(of fm: FMMap) -> FMMap {
        fm.removing(Set(knownKeys))
    }
}

public func newRecordID() -> String { UUID().uuidString }

// MARK: - Front-matter field helpers

struct FieldReader {
    let fm: FMMap

    func string(_ k: String) -> String? {
        guard let v = fm[k], !v.isNull else { return nil }
        return v.scalarText
    }

    func nonEmptyString(_ k: String) -> String? {
        guard let s = string(k)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return s
    }

    func bool(_ k: String, default d: Bool = false) -> Bool { fm[k]?.boolValue ?? d }

    func timestamp(_ k: String) -> Date? { string(k).flatMap(Timestamp.parse) }

    func planDate(_ k: String) -> PlanDate? { string(k).flatMap(PlanDate.init) }

    func stringArray(_ k: String) -> [String] {
        switch fm[k] {
        case .array(let a): return a.compactMap(\.scalarText)
        case .string(let s):
            // Tolerate "a, b" written by hand.
            return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        default: return []
        }
    }
}

struct FieldWriter {
    var fm = FMMap()

    mutating func set(_ k: String, _ v: FMValue) { fm[k] = v }
    mutating func set(_ k: String, _ s: String?) { fm[k] = s.map(FMValue.string) ?? .null }
    mutating func set(_ k: String, _ b: Bool) { fm[k] = .bool(b) }
    mutating func set(_ k: String, timestamp d: Date?) { fm[k] = d.map { .string(Timestamp.format($0)) } ?? .null }
    mutating func set(_ k: String, _ d: PlanDate?) { fm[k] = d.map { .string($0.description) } ?? .null }
    mutating func set(_ k: String, _ a: [String]) { fm[k] = .array(a.map(FMValue.string)) }
    /// Writes the key only when the value is not nil (keeps files short for optional extras).
    mutating func setIfPresent(_ k: String, _ s: String?) { if let s { fm[k] = .string(s) } }

    func finish(extra: FMMap) -> FMMap {
        var out = fm
        for e in extra where out[e.key] == nil { out[e.key] = e.value }
        return out
    }
}

func normalizedTags(_ tags: [String]) -> [String] {
    var seen = Set<String>()
    return tags.compactMap { raw in
        var t = raw.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard !t.isEmpty, seen.insert(t.lowercased()).inserted else { return nil }
        return t
    }
}

public enum TagList {
    /// Trims, drops a leading `#` and empty entries, and removes case-insensitive duplicates (first spelling wins).
    public static func normalized(_ tags: [String]) -> [String] { normalizedTags(tags) }
}
