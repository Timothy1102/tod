import Foundation
import Testing
@testable import TodCore

@Suite("What is left from before the app's rename")
struct FormerNameTests {
    @Test("Links from then are read as links of now")
    func links() {
        func current(_ s: String) -> String { FormerName.current(URL(string: s)!).absoluteString }
        #expect(current("notebook://todo/7C0E-AB") == "tod://todo/7C0E-AB")
        #expect(current("NOTEBOOK://search?q=a%20b") == "tod://search?q=a%20b")
        #expect(current("notebook-dev://new/note") == "tod-dev://new/note")
        #expect(current("tod://note/1") == "tod://note/1")
        #expect(current("https://notebook.example/x") == "https://notebook.example/x")
        #expect(current("notebooks://x") == "notebooks://x")
    }

    @Test("The former bundle ID, whatever the prefix")
    func bundleIDs() {
        #expect(FormerName.bundleID(of: "com.example.tod") == "com.example.notebook")
        #expect(FormerName.bundleID(of: "com.example.tod.dev") == "com.example.notebook.dev")
        #expect(FormerName.bundleID(of: "com.todcheck.tod.dev") == "com.todcheck.notebook.dev")
        #expect(FormerName.bundleID(of: "com.example.other") == nil)
    }

    @Test("Links of the app are found in text, then and now; schemes that only start alike are not")
    func inText() {
        func found(_ s: String) -> [String] { WebLinks.find(in: s).map(\.url.absoluteString) }
        #expect(found("See tod://note/abc-123 for more") == ["tod://note/abc-123"])
        #expect(found("See tod-dev://note/abc-123 for more") == ["tod-dev://note/abc-123"])
        #expect(found("See notebook://note/abc-123 for more") == ["notebook://note/abc-123"])
        #expect(found("See todoist://task?id=1 for more") == [])
    }

    @Test("A mirrored reminder from then belongs to its todo, and its marker wins over a link in the text")
    func reminders() {
        #expect(ReminderMirrorPlanner.todoID(inNotes: "Call\n\nnotebook://todo/A1", scheme: "tod") == "A1")
        #expect(ReminderMirrorPlanner.todoID(inNotes: "Call\n\nnotebook://todo/A1", scheme: "tod-dev") == nil)
        #expect(ReminderMirrorPlanner.todoID(inNotes: "Call\n\nnotebook-dev://todo/A1", scheme: "tod-dev") == "A1")
        #expect(ReminderMirrorPlanner.todoID(inNotes: "See tod://todo/OTHER\n\nnotebook://todo/A1", scheme: "tod") == "A1")
        #expect(ReminderMirrorPlanner.todoID(inNotes: "See notebook://todo/OTHER\n\ntod://todo/A1", scheme: "tod") == "A1")
    }

    @Test("The IDs of repeating todos don't change with the app's name")
    func nextOccurrence() {
        // From the version before the rename.
        #expect(Todo.nextOccurrenceID(after: "7C0E-AB") == "39A92D68-9F4B-8447-B1DB-A95F10D28CD4")
    }
}
