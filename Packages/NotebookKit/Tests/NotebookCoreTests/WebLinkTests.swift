import Foundation
import Testing
@testable import NotebookCore

@Suite("Web addresses in plain text")
struct WebLinkTests {
    private func found(_ text: String) -> [String] {
        WebLinks.find(in: text).map { (text as NSString).substring(with: $0.range) }
    }

    @Test func addressesAreFound() {
        #expect(found("See https://example.com/plan?x=1 and www.example.org.") == ["https://example.com/plan?x=1", "www.example.org"])
        #expect(found("(http://example.com)") == ["http://example.com"])
        #expect(found("Ask tim@example.com today") == ["tim@example.com"])
        #expect(WebLinks.find(in: "Ask tim@example.com").first?.url.absoluteString == "mailto:tim@example.com")
        #expect(WebLinks.find(in: "www.example.org").first?.url.scheme?.hasPrefix("http") == true)
        // Offsets count as text views do.
        #expect(WebLinks.find(in: "🏡 https://example.com").first?.range == NSRange(location: 3, length: 19))
    }

    @Test func ordinaryTextIsLeftAlone() {
        for text in ["notes.md", "Read report.pdf", "5pm @Errands", "file:///etc/hosts", "a://", "call 030 1234567", ""] {
            #expect(found(text).isEmpty, "\(text)")
        }
    }

    @Test func shortTexts() {
        #expect(URL(string: "https://www.example.com/")!.shortText == "example.com")
        #expect(URL(string: "https://example.com/plan?x=1")!.shortText == "example.com/plan")
        #expect(URL(string: "mailto:tim@example.com")!.shortText == "tim@example.com")
    }
}

@Suite("Rows of notes")
struct PreviewTests {
    @Test func linesAreSeparated() {
        #expect(PlainText.preview(markdown: "- Boxes\n- Tape\n- Labels\n", title: "Moving") == "Boxes · Tape · Labels")
        #expect(PlainText.preview(markdown: "First sentence.\n\nSecond one", title: "") == "First sentence. Second one")
        #expect(PlainText.preview(markdown: "# Moving\n\nBoxes", title: "Moving") == "Boxes")
    }

    @Test func templatePlaceholdersAreReadable() {
        #expect(NoteTemplates.readable("Meeting {{date}}") == "Meeting ‹date›")
        #expect(NoteTemplates.readable("{{date:yyyy-MM-dd}} {{ title }} {{other}}") == "‹date› ‹title› {{other}}")
    }
}
