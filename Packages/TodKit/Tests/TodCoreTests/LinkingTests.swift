import Foundation
import Testing
@testable import TodCore

@Suite("Attachments in Markdown")
struct AttachmentMarkdownTests {
    @Test func imageAndFileLinesBecomeBlocks() {
        let md = """
        Before

        ![A cat](../attachments/1.png)

        [Report (final).pdf](../attachments/2.pdf)

        ![](<../attachments/a b.jpg>)

        Text ![inline](x.png) stays text
        """
        let doc = BlockDocument(markdown: md)
        #expect(doc.blocks == [
            Block(.paragraph, text: "Before"),
            Block(.image(source: "../attachments/1.png", alt: "A cat")),
            Block(.file(source: "../attachments/2.pdf", name: "Report (final).pdf")),
            Block(.image(source: "../attachments/a b.jpg", alt: "")),
            Block(.paragraph, InlineText([InlineRun("Text "), InlineRun("![inline](x.png)", .raw), InlineRun(" stays text")])),
        ])
        #expect(doc.markdown == md + "\n")
    }

    @Test func linksOutsideAttachmentsStayLinks() {
        let doc = BlockDocument(markdown: "[Site](https://example.com)\n")
        #expect(doc.blocks == [Block(.paragraph, InlineText([InlineRun("Site", link: "https://example.com")]))])
    }

    @Test func webImagesAndAnchorsRoundTrip() {
        let md = "![logo](https://example.com/logo.png) ^img-1\n"
        let doc = BlockDocument(markdown: md)
        #expect(doc.blocks == [Block(.image(source: "https://example.com/logo.png", alt: "logo"), id: "img-1")])
        #expect(doc.markdown == md)
    }

    @Test func labelsAreEscaped() {
        let doc = BlockDocument([Block(.file(source: "../attachments/x.pdf", name: "a [b] \\ c"))])
        #expect(doc.markdown == "[a \\[b\\] \\\\ c](../attachments/x.pdf)\n")
        #expect(BlockDocument(markdown: doc.markdown) == doc)
    }

    @Test func namesOfNewFilesSayWhatTheyAre() {
        let day = LocalDate("2026-12-23")!
        #expect(AttachmentPath.directory(folders: ["Work", "Clients & Co."], title: "Trip to Huế (draft)", created: day) == "Work/Clients-Co/Trip-to-Huế-draft")
        #expect(AttachmentPath.directory(folders: [], title: "Tod.app", created: day) == "Tod-app", "not an app for Finder")
        #expect(AttachmentPath.directory(folders: ["🎉"], title: " ", created: day) == "Untitled/Untitled-2026-12-23")
        #expect(AttachmentPath.directory(folders: ["../.."], title: "../x", created: day) == "Untitled/x")
        #expect(AttachmentPath.component(String(repeating: "ế", count: 300)).utf8.count <= 80)

        // Pictures of todos are told from the files of notes by their directory.
        let todo = AttachmentPath.directory(ofTodoIn: "Bank", title: "Call", created: day)
        #expect(todo == "Todos/Bank/Call" && AttachmentPath.isOfTodo(todo + "/a.png"))
        #expect(AttachmentPath.directory(ofTodoIn: nil, title: "", created: day) == "Todos/Untitled-2026-12-23")
        for (folders, title) in [(["Todos"], "Call"), (["todos"], "Call"), ([], "Todos"), (["Work", "Todos"], "Call")] {
            #expect(!AttachmentPath.isOfTodo(AttachmentPath.directory(folders: folders, title: title, created: day) + "/a.png"))
        }
        #expect(AttachmentPath.directory(folders: ["todos"], title: "Call", created: day) == "todos-Notes/Call", "Todos/ to a disk that ignores case")

        let name = AttachmentPath.newFileName("Report (final)", extension: "PDF")
        #expect(name.wholeMatch(of: /Report-final-[0-9a-f]{8}\.pdf/) != nil)
        #expect(name != AttachmentPath.newFileName("Report (final)", extension: "PDF"))
        #expect(AttachmentPath.newFileName("", extension: "").hasPrefix("File-"))
        let locked = AttachmentPath.newLockedFileName(extension: "png")
        #expect(locked.hasSuffix(".png.locked"))
        #expect(AttachmentPath.hasUniqueName("Work/" + name) && AttachmentPath.hasUniqueName(locked))
        #expect(!AttachmentPath.hasUniqueName("Work/photo.png"))

        // The links need no escaping, and are found again.
        let path = AttachmentPath.directory(folders: ["Công việc"], title: "Kế hoạch (1)", created: day) + "/" + name
        let md = BlockDocument([Block(.file(source: AttachmentPath.source(fileName: path), name: "Report (final).pdf"))]).markdown
        #expect(md == "[Report (final).pdf](../attachments/\(path))\n")
        #expect(AttachmentPath.referenced(inMarkdown: md) == [path])
        #expect(AttachmentPath.shownNames(inMarkdown: md) == [path: "Report (final).pdf"])
        #expect(AttachmentPath.renaming([path: "a/b.pdf"], inMarkdown: md) == "[Report (final).pdf](../attachments/a/b.pdf)\n")
        // Moved to another directory by hand, link included: still in use.
        #expect(AttachmentPath.mentioned([path], in: "[x](../attachments/Old/\(name))") == [path])
    }

    @Test func attachmentPaths() {
        #expect(AttachmentPath.source(fileName: "x.png") == "../attachments/x.png")
        #expect(AttachmentPath.fileName(fromSource: "../attachments/x.png") == "x.png")
        #expect(AttachmentPath.fileName(fromSource: "attachments/a%20b.png") == "a b.png")
        #expect(AttachmentPath.fileName(fromSource: "../attachments/../notes/x.md") == nil)
        #expect(AttachmentPath.fileName(fromSource: "https://a.b/attachments/x.png") == nil)
        #expect(AttachmentPath.fileName(fromSource: "../attachments/Work/Trip/x.png") == "Work/Trip/x.png")
        for bad in ["Work/../../x", "Work//x", "/x", "Work/", ".", "Work/./x"] {
            #expect(AttachmentPath.fileName(fromSource: "../attachments/" + bad) == nil)
        }
        #expect(AttachmentPath.isImage(fileName: "a.HEIC"))
        #expect(!AttachmentPath.isImage(fileName: "a.pdf"))
        #expect(AttachmentPath.referenced(inMarkdown: "![](../attachments/a.png)\n\n[f](../attachments/b.pdf) [x](https://x.y)") == ["a.png", "b.pdf"])
    }

    @Test func plainTextAndExports() {
        let md = "![Cat](../attachments/1.png)\n\n[Plan.pdf](../attachments/2.pdf)\n"
        #expect(PlainText.from(markdown: md) == "Cat\nPlan.pdf")
        #expect(NoteExport.plainText(title: "", markdown: md) == "[Image: Cat]\n\n[File: Plan.pdf]\n")
        let html = NoteExport.html(title: "", markdown: md) { _ in URL(fileURLWithPath: "/tmp/1.png") }
        #expect(html.contains("<img src=\"file:///tmp/1.png\" alt=\"Cat\">"))
        #expect(html.contains("Plan.pdf"))
    }
}

@Suite("Note links")
struct NoteLinkTests {
    @Test func destinations() {
        #expect(NoteLinks.destination(noteID: "ABC-1") == "../notes/ABC-1.md")
        #expect(NoteLinks.noteID(fromDestination: "../notes/ABC-1.md") == "ABC-1")
        #expect(NoteLinks.noteID(fromDestination: "notes/daily-2026-12-21.md") == "daily-2026-12-21")
        #expect(NoteLinks.noteID(fromDestination: "https://x.y/notes/a.md") == nil)
        #expect(NoteLinks.wikiTitle("[[Project plan|the plan]]") == "Project plan")
        #expect(NoteLinks.wikiTitle("[[ ]]") == nil)
    }

    @Test func referencesFindLinksAndWikiTitles() {
        let md = """
        See [the plan](../notes/A.md) and [[Meeting Notes]].

        - [again](../notes/A.md), [[meeting notes|again]], [B](notes/B.md)

        ```
        [code](../notes/C.md)
        ```
        """
        let refs = NoteLinks.references(inMarkdown: md)
        #expect(refs.noteIDs == ["A", "B"])
        #expect(refs.titles == ["Meeting Notes"])
        #expect(refs.keys == ["id:A", "id:B", "title:meeting notes"])
        #expect(NoteLinks.keys(pointingTo: "A", title: " Plan ") == ["id:A", "title:plan"])
    }

    @Test func noteLinksRoundTrip() {
        let doc = BlockDocument([Block(.paragraph, InlineText([InlineRun("See "), InlineRun("Plan (v2)", link: NoteLinks.destination(noteID: "X"))]))])
        #expect(doc.markdown == "See [Plan (v2)](../notes/X.md)\n")
        #expect(BlockDocument(markdown: doc.markdown) == doc)
    }

    @Test func tidyExportPointsLinksAtExportedFiles() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let folder = Folder(name: "Work", now: t0)
        let plan = Note(id: "P", title: "Plan", body: "Hi\n", folder: folder.id, now: t0)
        let index = Note(id: "I", title: "Index", body: "[Plan](../notes/P.md) and [gone](../notes/Z.md)\n", now: t0)
        let files = TidyExport.files(notes: [plan, index], todos: [], projects: [], folders: [folder], areas: [])
        let text = files.first { $0.path == "Notes/Index.md" }!.text
        #expect(text.contains("[Plan](Work/Plan.md)"))
        #expect(text.contains("[gone](../notes/Z.md)"))
        #expect(TidyExport.rewriteNoteLinks("[x](../notes/P.md)", from: ["Notes", "Other"], to: ["P": ["Notes", "Work", "My plan.md"]])
            == "[x](<../Work/My plan.md>)")
    }
}

@Suite("Templates and daily notes")
struct TemplateTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }
    let locale = Locale(identifier: "en_GB")
    /// Monday 21 December 2026, 09:14 in Berlin.
    let monday = Date(timeIntervalSince1970: 1_797_840_840)

    @Test func placeholders() {
        let s = NoteTemplates.expand("{{weekday}} {{date}} {{ date : yyyy-MM-dd }} {{date:HH:mm}} {{title}} {{unknown}}",
                                     date: monday, title: "T", calendar: calendar, locale: locale)
        #expect(s == "Monday 21 Dec 2026 2026-12-21 09:14 T {{unknown}}")
        #expect(NoteTemplates.expand("no placeholders", date: monday) == "no placeholders")
        #expect(NoteTemplates.expand("{{time}}", date: monday, calendar: calendar, locale: locale).contains("9:14"))
    }

    @Test func instantiateDropsAnchorsAndKeepsTags() {
        var template = Note(title: "Meeting {{date:d MMM}}", body: "# {{title}}\n\n- [ ] Follow up ^t-123456\n", tags: ["meeting"])
        template.template = .note
        let note = NoteTemplates.instantiate(template, folder: "F", now: monday, calendar: calendar, locale: locale)
        #expect(note.title == "Meeting 21 Dec")
        #expect(note.body == "# Meeting 21 Dec\n\n- [ ] Follow up\n")
        #expect(note.tags == ["meeting"])
        #expect(note.folder == "F")
        #expect(note.template == nil)
        #expect(note.id != template.id)
    }

    @Test func templateKindInFrontMatter() throws {
        var n = Note(title: "T")
        n.template = .daily
        n.daily = LocalDate(year: 2026, month: 12, day: 21)
        let back = try Note.decode(n.encoded(), fallbackID: n.id)
        #expect(back.template == .daily)
        #expect(back.daily == n.daily)
        #expect(TemplateKind(.bool(true)) == .note)
        #expect(TemplateKind(.bool(false)) == nil)
        #expect(TemplateKind(.string("Daily")) == .daily)
        #expect(TemplateKind(.null) == nil)
        // Ordinary notes don't gain the keys.
        let plain = RecordCodec.encodeString(Note(title: "x").file, kind: .note)
        #expect(!plain.contains("template") && !plain.contains("daily"))
    }

    @Test func dailyNote() {
        let day = LocalDate(year: 2026, month: 12, day: 21)
        #expect(DailyNote.id(for: day) == "daily-2026-12-21")
        #expect(DailyNote.day(fromID: "daily-2026-12-21") == day)
        #expect(DailyNote.day(fromID: "other") == nil)
        #expect(DailyNote.title(for: day, calendar: calendar, locale: locale) == "Mon, 21 Dec 2026")

        let plain = DailyNote.make(for: day, template: nil, now: monday, calendar: calendar, locale: locale)
        #expect(plain.id == "daily-2026-12-21")
        #expect(plain.daily == day)
        #expect(plain.body == "")

        var template = Note(title: "Daily", body: "## {{weekday}} ^x-1\n\n- [ ] \n")
        template.template = .daily
        let made = DailyNote.make(for: day.adding(days: 1, calendar: calendar), template: template, now: monday, calendar: calendar, locale: locale)
        #expect(made.id == "daily-2026-12-22")
        #expect(made.title == "Tue, 22 Dec 2026")
        #expect(made.body == "## Tuesday\n\n- [ ]\n")
        #expect(made.template == nil)
    }
}

@Suite("Checklist lines linked to todos")
struct LineTodoTests {
    @Test func anchors() {
        let a = LineTodoLink.newAnchor()
        #expect(a.wholeMatch(of: /t-[0-9a-f]{6}/) != nil)
        let doc = BlockDocument(markdown: "- [ ] Call **Bob** ^\(a)\n")
        #expect(doc.blocks.first?.id == a)
    }

    @Test func todoChangesReachTheLine() {
        let body = "Intro\n\n- [ ] Call **Bob** ^t-1\n- [ ] Other ^t-2\n"
        var todo = Todo(title: "Call Bob")
        // Same text, still open: nothing to do (formatting on the line is kept).
        #expect(LineTodoLink.applying(todo, toNoteBody: body, anchor: "t-1") == nil)
        todo.setStatus(.done)
        #expect(LineTodoLink.applying(todo, toNoteBody: body, anchor: "t-1") == "Intro\n\n- [x] Call **Bob** ^t-1\n- [ ] Other ^t-2\n")
        todo.title = "Call Bob back"
        #expect(LineTodoLink.applying(todo, toNoteBody: body, anchor: "t-1") == "Intro\n\n- [x] Call Bob back ^t-1\n- [ ] Other ^t-2\n")
        #expect(LineTodoLink.applying(todo, toNoteBody: body, anchor: "t-9") == nil)
    }

    @Test func linesOfANote() {
        let lines = LineTodoLink.lines(inNoteBody: "- [x] Done thing ^t-1\n\nPara ^p-1\n\n- [ ] plain\n")
        #expect(lines.count == 2)
        #expect(lines["t-1"]?.title == "Done thing")
        #expect(lines["t-1"]?.checked == true)
        #expect(lines["p-1"]?.checked == nil)
    }
}
