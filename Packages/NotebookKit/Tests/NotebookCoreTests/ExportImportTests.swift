import Foundation
import Testing
@testable import NotebookCore

@Suite("Note export")
struct NoteExportTests {
    let body = """
    Discussed the **launch** plan with [Sam](https://example.com).

    - [ ] Send follow-up email ^t-91b2
    - [x] Book the room
      - nested bullet

    1. First
    2. Second

    > A quote

    ```swift
    let x = 1 < 2
    ```

    ---

    """

    @Test func markdownStartsWithTitleAndDropsAnchors() {
        let md = NoteExport.markdown(title: "Meeting notes", markdown: body)
        #expect(md.hasPrefix("# Meeting notes\n\nDiscussed the **launch** plan"))
        #expect(!md.contains("^t-91b2"))
        #expect(md.contains("- [ ] Send follow-up email\n"))
        #expect(!md.hasPrefix("---"))
    }

    @Test func titleIsNotRepeatedWhenTheBodyStartsWithIt() {
        let md = NoteExport.markdown(title: "Plan", markdown: "# Plan\n\nText\n")
        #expect(md == "# Plan\n\nText\n")
        #expect(NoteExport.markdown(title: "", markdown: "Just text\n") == "Just text\n")
        #expect(NoteExport.markdown(title: "Plan", markdown: "") == "# Plan\n")
    }

    @Test func plainTextKeepsMarkersAndDropsFormatting() {
        let text = NoteExport.plainText(title: "Meeting notes", markdown: body)
        #expect(text.hasPrefix("Meeting notes\n=============\n\nDiscussed the launch plan with Sam."))
        #expect(text.contains("☐ Send follow-up email\n☑ Book the room\n    • nested bullet"))
        #expect(text.contains("1. First\n2. Second"))
        #expect(text.contains("  A quote"))
        #expect(text.contains("    let x = 1 < 2"))
        #expect(!text.contains("**"))
        #expect(!text.contains("^t-91b2"))
        #expect(text.hasSuffix("———\n"))
    }

    @Test func htmlEscapesAndStructures() {
        let html = NoteExport.html(title: "A <b> & c", markdown: body + "\n<script>alert(1)</script>\n\n[x](javascript:alert(1))\n")
        #expect(html.contains("<title>A &lt;b&gt; &amp; c</title>"))
        #expect(html.contains("<h1>A &lt;b&gt; &amp; c</h1>"))
        #expect(html.contains("<strong>launch</strong>"))
        #expect(html.contains("<a href=\"https://example.com\">Sam</a>"))
        #expect(html.contains("<li class=\"task\"><span class=\"box\">☐</span> <span class=\"text\">Send follow-up email</span></li>"))
        #expect(html.contains("<li class=\"task done\">"))
        #expect(html.contains("<ol>\n<li>First</li>\n<li>Second</li>\n</ol>"))
        #expect(html.contains("<pre><code>let x = 1 &lt; 2</code></pre>"))
        #expect(html.contains("<hr>"))
        #expect(!html.contains("<script>"))
        #expect(!html.contains("javascript:"))
        // Lists are balanced.
        #expect(html.components(separatedBy: "<ul").count == html.components(separatedBy: "</ul>").count)
        #expect(html.components(separatedBy: "<ol").count == html.components(separatedBy: "</ol>").count)
    }

    @Test func safeFileNames() {
        #expect(ExportFileName.safe("Plan: Q1/Q2") == "Plan- Q1-Q2")
        #expect(ExportFileName.safe("  ..hidden?  ") == "hidden")
        #expect(ExportFileName.safe("") == "Untitled")
        #expect(ExportFileName.safe("a\nb\tc") == "a b c")
        #expect(ExportFileName.safe(String(repeating: "x", count: 300)).count == 100)
        var taken = Set<String>()
        #expect(ExportFileName.unique("Note", ext: "md", taken: &taken) == "Note.md")
        #expect(ExportFileName.unique("note", ext: "md", taken: &taken) == "note 2.md")
        #expect(ExportFileName.unique("Note", ext: "md", taken: &taken) == "Note 3.md")
    }
}

@Suite("Tidy export")
struct TidyExportTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func layoutFollowsFoldersProjectsAndAreas() throws {
        let work = Folder(name: "Work", now: t0)
        let meetings = Folder(name: "Meetings", parent: work.id, now: t0)
        var gone = Folder(name: "Gone", now: t0)
        gone.deleted = t0
        let notes = [
            Note(title: "Kickoff", body: "Hello ^b1\n\n![](../attachments/abc.png)\n", folder: meetings.id, tags: ["work"], now: t0),
            Note(title: "Kickoff", body: "Second one\n", folder: meetings.id, now: t0 + 1),
            Note(title: "Loose: thoughts", body: "", now: t0),
            Note(title: "Old", body: "", folder: work.id, archived: true, now: t0),
            Note(title: "In a trashed folder", body: "", folder: gone.id, now: t0),
            { var n = Note(title: "Trashed", now: t0); n.deleted = t0; return n }(),
        ]
        let area = Area(name: "Personal", now: t0)
        let project = Project(title: "Move house", area: area.id, deadline: PlanDate("2027-01-31"), body: "Boxes!\n", now: t0)
        var parent = Todo(title: "Pack", start: PlanDate("2027-01-10"), project: project.id, tags: ["home"], body: "Kitchen first", now: t0)
        parent.priority = .high
        let child = Todo(title: "Buy tape", project: project.id, parent: parent.id, now: t0)
        var done = Todo(title: "Find flat", status: .done, project: project.id, now: t0)
        done.completed = t0
        let loose = Todo(title: "Call *bank*", deadline: PlanDate("2027-01-02T17:00"), now: t0)
        let someday = Todo(title: "Learn piano", someday: true, now: t0)

        let files = TidyExport.files(notes: notes, todos: [parent, child, done, loose, someday], projects: [project],
                                     folders: [work, meetings, gone], areas: [area])
        let byPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.text) })
        #expect(Set(byPath.keys) == [
            "Notes/Work/Meetings/Kickoff.md", "Notes/Work/Meetings/Kickoff 2.md", "Notes/Loose- thoughts.md",
            "Archived Notes/Work/Old.md", "Notes/In a trashed folder.md",
            "Projects/Personal/Move house.md", "Todos.md",
        ])

        let kickoff = try #require(byPath["Notes/Work/Meetings/Kickoff.md"])
        #expect(kickoff.hasPrefix("---\ntags:\n- work\ncreated: ") || kickoff.hasPrefix("---\ntags: [work]\ncreated: "))
        #expect(kickoff.contains("# Kickoff\n\nHello\n"))
        #expect(kickoff.contains("![](../../../Attachments/abc.png)"))

        let moving = try #require(byPath["Projects/Personal/Move house.md"])
        #expect(moving.contains("deadline: 2027-01-31"))
        #expect(moving.contains("# Move house\n\nBoxes!\n"))
        #expect(moving.contains("## To Do\n\n- [ ] Pack (start 2027-01-10, high priority) #home\n  Kitchen first\n  - [ ] Buy tape\n"))
        #expect(moving.contains("## Completed\n\n- [x] Find flat (done "))

        let todos = try #require(byPath["Todos.md"])
        #expect(todos.contains("- [ ] Call \\*bank\\* (due 2027-01-02 17:00)"))
        #expect(todos.contains("## Someday\n\n- [ ] Learn piano"))
    }

    @Test func attachmentLinksAreRewrittenByDepth() {
        #expect(TidyExport.rewriteAttachmentLinks("![](../attachments/a.png) [f](attachments/b.pdf)", depth: 1)
            == "![](../Attachments/a.png) [f](../Attachments/b.pdf)")
        #expect(TidyExport.rewriteAttachmentLinks("![](<../attachments/a b.png>)", depth: 0) == "![](<Attachments/a b.png>)")
    }
}

@Suite("Markdown import")
struct MarkdownImportTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func source(_ path: String, _ text: String, modified: Date? = nil) -> MarkdownImport.Source {
        .init(path: path, data: Data(text.utf8), created: modified, modified: modified)
    }

    @Test func foldersBecomeNestedFolders() throws {
        let plan = MarkdownImport.plan([
            source("Inbox.md", "Hello\n"),
            source("Work/Meetings/Kickoff.md", "# Kickoff\n\nAgenda\n"),
            source("Work/Plan.markdown", "Plan body\n"),
            source(".obsidian/workspace.md", "x"),
            source("Work/.trash/Old.md", "x"),
            source("Pictures/photo.png", "x"),
            source("Empty/readme.txt", "plain"),
        ], rootName: "Vault", now: t0)

        #expect(plan.folders.map(\.name) == ["Vault", "Empty", "Work", "Meetings"])
        let root = try #require(plan.folders.first)
        #expect(plan.rootFolder == root.id)
        let work = try #require(plan.folders.first { $0.name == "Work" })
        let meetings = try #require(plan.folders.first { $0.name == "Meetings" })
        #expect(work.parent == root.id && meetings.parent == work.id)
        #expect(plan.skipped.map(\.path).sorted() == [".obsidian/workspace.md", "Pictures/photo.png", "Work/.trash/Old.md"])

        let kickoff = try #require(plan.notes.first { $0.title == "Kickoff" })
        #expect(kickoff.body == "Agenda\n")
        #expect(kickoff.folder == meetings.id)
        #expect(plan.notes.first { $0.title == "Inbox" }?.folder == root.id)
        #expect(plan.notes.first { $0.title == "readme" }?.body == "plain")
        #expect(Set(plan.notes.map(\.id)).count == 4)
    }

    @Test func frontMatterIsUsedAndKept() throws {
        let text = """
        ---
        id: OLD-ID
        title: From front matter
        tags: [a, "#b"]
        date: 2025-03-04
        aliases: [x]
        pinned: true
        ---
        # Different heading

        Body
        """
        let plan = MarkdownImport.plan([source("n.md", text, modified: t0)], rootName: nil, now: t0)
        let note = try #require(plan.notes.first)
        #expect(plan.folders.isEmpty && plan.rootFolder == nil)
        #expect(note.id != "OLD-ID")
        #expect(note.title == "From front matter")
        #expect(note.body.hasPrefix("# Different heading"))
        #expect(note.tags == ["a", "b"])
        #expect(note.pinned)
        #expect(LocalDate(note.created, calendar: Calendar(identifier: .gregorian).utc).description == "2025-03-04")
        #expect(note.updated == t0)
        #expect(note.extra["aliases"] != nil)
        #expect(note.extra["id"] == nil && note.extra["date"] != nil)
        #expect(note.folder == nil)
    }

    @Test func toleratesBrokenFrontMatterAndOtherEncodings() throws {
        let broken = MarkdownImport.plan([source("b.md", "---\ntitle: [unclosed\nno end\n")], rootName: nil, now: t0)
        #expect(broken.notes.first?.title == "b")
        #expect(broken.notes.first?.body.contains("unclosed") == true)

        let latin1 = MarkdownImport.Source(path: "Café.md", data: "Crème brûlée".data(using: .isoLatin1)!)
        #expect(MarkdownImport.plan([latin1], rootName: nil, now: t0).notes.first?.body == "Crème brûlée")

        let crlf = MarkdownImport.plan([source("w.md", "# Win\r\n\r\nline\r\n")], rootName: nil, now: t0)
        #expect(crlf.notes.first?.title == "Win" && crlf.notes.first?.body == "line\n")
    }

    @Test func tidyExportRoundTripsThroughImport() throws {
        let original = Note(title: "Round trip", body: "Some **bold** text\n\n- [ ] item\n", tags: ["x"], now: t0)
        let files = TidyExport.files(notes: [original], todos: [], projects: [], folders: [], areas: [])
        let plan = MarkdownImport.plan(files.map { MarkdownImport.Source(path: $0.path, data: $0.data) }, rootName: "Export", now: t0 + 100)
        let note = try #require(plan.notes.first)
        #expect(note.title == original.title)
        #expect(note.body == original.body)
        #expect(note.tags == original.tags)
        #expect(note.created == original.created)
        #expect(plan.folders.map(\.name) == ["Export", "Notes"])
    }
}

private extension Calendar {
    var utc: Calendar {
        var c = self
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
}
