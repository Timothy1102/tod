import Foundation
import Testing
@testable import NotebookCore

@Suite("Search query")
struct SearchTests {
    @Test func splitsWordsPhrasesAndTags() {
        let q = SearchQuery(#"bank "transfer limit" #Finance #finance #"#)
        #expect(q.terms == ["bank", "transfer limit", "#"])
        #expect(q.tags == ["Finance"])
        #expect(SearchQuery("   ").isEmpty)
        #expect(SearchQuery("“smart quotes”").terms == ["smart quotes"])
        #expect(SearchQuery("a longest b").prefilterTerm == "longest")
        #expect(SearchQuery("#only").prefilterTerm == nil)
    }

    @Test func everyTermMustMatchSomeField() {
        let q = SearchQuery("call BANK")
        #expect(q.matches(fields: ["Call the bank", ""]))
        #expect(q.matches(fields: ["Call", "the bank tomorrow"]))
        #expect(!q.matches(fields: ["Call mum", ""]))
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(SearchQuery("cafe").matches(fields: ["Meet at Café Müller"]))
        #expect(SearchQuery("MULLER").matches(fields: ["Meet at Café Müller"]))
    }

    @Test func tagFilters() {
        let q = SearchQuery("#work report")
        #expect(q.matches(fields: ["Weekly report"], tags: ["Work", "planning"]))
        #expect(!q.matches(fields: ["Weekly report"], tags: ["planning"]))
        #expect(SearchQuery("#work").matches(fields: [], tags: ["work"]))
    }

    @Test func segmentsHighlightEveryMatch() {
        #expect(SearchQuery("an").segments(of: "Banana") == [
            .init(text: "B", isMatch: false), .init(text: "anan", isMatch: true), .init(text: "a", isMatch: false),
        ])
        #expect(SearchQuery("a").segments(of: "a b a") == [
            .init(text: "a", isMatch: true), .init(text: " b ", isMatch: false), .init(text: "a", isMatch: true),
        ])
        // Overlapping terms merge into one highlight.
        #expect(SearchQuery("bank ank").segments(of: "the bank") == [
            .init(text: "the ", isMatch: false), .init(text: "bank", isMatch: true),
        ])
        #expect(SearchQuery("zzz").segments(of: "abc") == [.init(text: "abc", isMatch: false)])
    }

    @Test func snippetIsTheMatchingLineAroundTheMatch() throws {
        let text = "First line\n" + String(repeating: "word ", count: 30) + "needle here " + String(repeating: "tail ", count: 40)
        let snippet = try #require(SearchQuery("needle").snippet(in: text, maxLength: 60, lead: 20))
        let joined = snippet.map(\.text).joined()
        #expect(joined.hasPrefix("…"))
        #expect(joined.hasSuffix("…"))
        #expect(!joined.contains("First line"))
        #expect(snippet.contains(.init(text: "needle", isMatch: true)))
        // Starts at a word boundary.
        #expect(joined.dropFirst().hasPrefix("word"))
        #expect(SearchQuery("absent").snippet(in: text) == nil)

        let short = try #require(SearchQuery("two").snippet(in: "one two three"))
        #expect(short.map(\.text).joined() == "one two three")
    }
}
