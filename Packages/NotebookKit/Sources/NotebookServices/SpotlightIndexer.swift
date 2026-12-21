import CoreSpotlight
import Foundation
import NotebookCore
import UniformTypeIdentifiers

/// One note or todo as Spotlight shows it.
public struct SpotlightRecord: Sendable, Hashable {
    /// "note/<id>" or "todo/<id>": the searchable item's identifier.
    public var key: String
    public var title: String
    /// Shown under the title, and searched.
    public var text: String
    public var keywords: [String]
    public var updated: Date

    public init(key: String, title: String, text: String, keywords: [String] = [], updated: Date) {
        self.key = key
        self.title = title
        self.text = text
        self.keywords = keywords
        self.updated = updated
    }

    public var domain: String { String(key.prefix { $0 != "/" }) }

    var fingerprint: String {
        StableHash.hex([key, title, text, keywords.joined(separator: ","), String(Int(updated.timeIntervalSince1970))].joined(separator: "\u{1F}"))
    }
}

/// Keeps the system's Spotlight index in step with the notes and todos (PLAN.md 3.4).
///
/// `update` compares every record with what was indexed last time (a fingerprint per record, kept in a
/// small file) and sends Spotlight only the difference, so calling it after every change is cheap.
public actor SpotlightIndexer {
    private let index: CSSearchableIndex
    private let stateURL: URL
    private var indexed: [String: String]?

    /// Longest text handed to Spotlight per record.
    static let maxText = 10_000

    public init(name: String, stateURL: URL) {
        index = CSSearchableIndex(name: name)
        self.stateURL = stateURL
    }

    public struct Change: Sendable, Equatable {
        public var added: [String]
        public var removed: [String]
    }

    /// Pure diff, for tests: what to index and what to remove.
    public static func diff(_ records: [SpotlightRecord], indexed: [String: String]) -> Change {
        var added: [String] = []
        var seen = Set<String>()
        for r in records {
            seen.insert(r.key)
            if indexed[r.key] != r.fingerprint { added.append(r.key) }
        }
        return Change(added: added, removed: indexed.keys.filter { !seen.contains($0) }.sorted())
    }

    /// Makes the index hold exactly `records`.
    public func update(_ records: [SpotlightRecord]) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        var state = indexed ?? load()
        let change = Self.diff(records, indexed: state)
        guard !change.added.isEmpty || !change.removed.isEmpty else {
            indexed = state
            return
        }
        let byKey = Dictionary(records.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let items = change.added.compactMap { byKey[$0] }.map(Self.item)
        for batch in stride(from: 0, to: items.count, by: 500) {
            try await index.indexSearchableItems(Array(items[batch..<min(batch + 500, items.count)]))
        }
        if !change.removed.isEmpty {
            try await index.deleteSearchableItems(withIdentifiers: change.removed)
        }
        for key in change.added { state[key] = byKey[key]?.fingerprint }
        for key in change.removed { state[key] = nil }
        indexed = state
        save(state)
    }

    /// Empties the index (a different folder, a rebuilt index).
    public func reset() async throws {
        indexed = [:]
        save([:])
        try await index.deleteAllSearchableItems()
    }

    private static func item(_ r: SpotlightRecord) -> CSSearchableItem {
        let a = CSSearchableItemAttributeSet(contentType: .text)
        a.title = r.title.isEmpty ? String(localized: "Untitled") : r.title
        a.contentDescription = String(r.text.prefix(300))
        a.textContent = String(r.text.prefix(maxText))
        a.keywords = r.keywords
        a.contentModificationDate = r.updated
        let item = CSSearchableItem(uniqueIdentifier: r.key, domainIdentifier: r.domain, attributeSet: a)
        // Keep items until removed explicitly (the default is 30 days).
        item.expirationDate = .distantFuture
        return item
    }

    private func load() -> [String: String] {
        guard let data = try? Data(contentsOf: stateURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func save(_ state: [String: String]) {
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }
}
