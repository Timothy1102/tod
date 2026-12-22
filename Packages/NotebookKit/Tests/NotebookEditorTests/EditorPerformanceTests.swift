#if os(macOS)
import AppKit
import Testing
@testable import NotebookCore
@testable import NotebookEditor

@MainActor
@Suite("Editor performance")
struct EditorPerformanceTests {
    /// PLAN.md 4.4: typing in a 20,000-word note. What runs per keystroke, and per save, without a screen.
    @Test func twentyThousandWords() throws {
        let clock = ContinuousClock()
        let line = "The quick brown fox jumps over the **lazy** dog and keeps running through the long green field today.\n\n"
        let md = (0..<1_100).map { "\($0) " + line }.joined()
        #expect(md.split(whereSeparator: \.isWhitespace).count >= 19_800)
        let h = Harness(md)
        let end = h.text.utf16.count
        for (name, at) in [("start", 0), ("middle", end / 2), ("end", end - 1)] {
            h.caret(at)
            let start = clock.now
            for _ in 0..<50 { h.type("a") }
            let each = (clock.now - start) / 50
            print("perf: keystroke at the \(name): \(each)")
            #expect(each < .milliseconds(30))
        }
        let first = clock.now
        _ = h.engine.markdown
        print("perf: text to Markdown (first save): \(clock.now - first)")
        h.type("b")
        let t = clock.now
        let saved = h.engine.markdown
        print("perf: text to Markdown (each later save): \(clock.now - t)")
        #expect(clock.now - t < .seconds(3))
        #expect(saved == h.engine.document.markdown)
    }
}
#endif
