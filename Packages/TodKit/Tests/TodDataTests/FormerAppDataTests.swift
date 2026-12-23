import Foundation
import SwiftData
import Testing
import TodCore
import TodSync
@testable import TodData

@Suite("Taking over the data of the app under its former bundle ID")
@MainActor
struct FormerAppDataTests {
    let support = FileManager.default.temporaryDirectory.appending(path: "tod-former-\(UUID().uuidString)", directoryHint: .isDirectory)
    let id = "test.\(UUID().uuidString.lowercased()).tod"
    var formerID: String { FormerName.bundleID(of: id)! }

    func database(_ bundleID: String) -> URL { support.appending(path: "\(bundleID)/Database", directoryHint: .isDirectory) }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    /// Runs it with these settings of the former app and this one, and returns this one's afterwards. Real `UserDefaults`
    /// would leave files in `~/Library/Preferences`.
    func takeOver(former: [String: Any] = [:], current: [String: Any] = [:]) throws -> [String: Any] {
        var result = current
        try FormerAppData.takeOver(support: support, bundleID: id, settings: { $0 == formerID ? former : current }, set: { result[$0] = $1 })
        return result
    }

    @Test("Settings and index, with the version history and edits not synced yet")
    func takesOver() throws {
        defer { try? FileManager.default.removeItem(at: support) }
        let old = database(formerID)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let note = Note(title: "Plan", body: "New\n")
        do {
            let store = IndexStore(container: try IndexStore.makeContainer(folder: old))
            try store.save(note)
            try store.saveVersion(note.path, content: Note(title: "Plan", body: "Old\n").file, reason: .snapshot, date: .now)
        }
        try Data("{}".utf8).write(to: support.appending(path: "\(formerID)/Spotlight-Index.json"))

        let settings = try takeOver(former: ["syncFolderBookmark": Data([1, 2]), "menuBar.size": 3], current: ["menuBar.size": 9])

        #expect(settings["syncFolderBookmark"] as? Data == Data([1, 2]))
        #expect(settings["menuBar.size"] as? Int == 9, "what was chosen here already stays")
        let store = IndexStore(container: try IndexStore.makeContainer(folder: database(id)))
        #expect(try store.record(Note.self, id: note.id)?.body == "New\n")
        #expect(try store.history(of: note.path).count == 1)
        #expect(store.dirtyCount == 1)
        #expect(!exists(support.appending(path: "\(id)/Spotlight-Index.json")), "or Spotlight would never get the notes")
        #expect(exists(old.appending(path: "Index.store")), "the old data stays")
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.appending(path: id).path(percentEncoded: false)) == ["Database"])
    }

    @Test("Only once: an index that is there already is never replaced")
    func onlyOnce() throws {
        defer { try? FileManager.default.removeItem(at: support) }
        for bundleID in [formerID, id] {
            try FileManager.default.createDirectory(at: database(bundleID), withIntermediateDirectories: true)
            try Data(bundleID.utf8).write(to: database(bundleID).appending(path: "Index.store"))
        }
        #expect(try takeOver(former: ["listColumnWidth": 300]).isEmpty)
        #expect(try Data(contentsOf: database(id).appending(path: "Index.store")) == Data(id.utf8))
    }

    @Test("Nothing to take over, nothing made")
    func nothingThere() throws {
        #expect(try takeOver(former: ["listColumnWidth": 300]).isEmpty)
        #expect(!exists(support))
    }
}
