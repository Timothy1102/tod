import Foundation
import Testing
@testable import NotebookServices

@Suite("Spotlight index diff")
struct SpotlightTests {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func indexesNewAndChangedRecordsAndRemovesGoneOnes() {
        let a = SpotlightRecord(key: "note/A", title: "A", text: "one", updated: date)
        let b = SpotlightRecord(key: "todo/B", title: "B", text: "", updated: date)
        var bEdited = b
        bEdited.title = "B2"
        let indexed = ["note/A": a.fingerprint, "todo/B": b.fingerprint, "note/Gone": "x"]

        let change = SpotlightIndexer.diff([a, bEdited, SpotlightRecord(key: "note/New", title: "N", text: "", updated: date)], indexed: indexed)
        #expect(change.added == ["todo/B", "note/New"])
        #expect(change.removed == ["note/Gone"])
        #expect(SpotlightIndexer.diff([a, b], indexed: ["note/A": a.fingerprint, "todo/B": b.fingerprint]) == .init(added: [], removed: []))
        #expect(a.domain == "note" && b.domain == "todo")
    }
}
