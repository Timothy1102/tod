import Foundation
import Testing
@testable import NotebookCore

@Suite("YAML front matter")
struct YAMLTests {
    @Test func roundTripsAwkwardStrings() throws {
        let strings = [
            "plain", "Meeting notes", "no", "Yes", "null", "~", "true", "123", "1.5", "-dash", "# hash",
            "a: b", "colon:", "  padded ", "quote \"inside\"", "back\\slash", "line\nbreak", "tab\there",
            "ümlaut", "日本語", "emoji 🎉", "[bracket]", "{brace}", "comma, here", "it's", "'leading", "*star",
            "&anchor", "!tag", "%percent", "@at", "`tick`", "12:30", "0x1F", ".5", "inf", "", "2026-12-22",
            "2026-12-21T09:14:00Z", "7C0E4A1B-1234-4ABC-9DEF-0123456789AB", "?question", "|pipe", ">gt",
        ]
        var m = FMMap()
        for (i, s) in strings.enumerated() { m["k\(i)"] = .string(s) }
        m["list"] = .array(strings.map(FMValue.string))
        let back = try YAMLCodec.parse(YAMLCodec.emit(m))
        #expect(back == m)
    }

    @Test func roundTripsNestedValues() throws {
        let m: FMMap = [
            "n": .null, "b": true, "i": 42, "neg": .int(-3), "d": .double(2.5), "whole": .double(3),
            "tags": .array(["work", "planning"]), "empty": .array([]),
            "reminders": .array([.map(["at": "2026-12-22T09:00"]), .map(["before-deadline": "P1D", "extra": 1])]),
            "source": .map(["note": "7C0E", "block": "t-91b2"]),
            "deep": .map(["inner": .map(["x": .array([1, 2])]), "s": "v"]),
            "emptyMap": .map(FMMap()),
            "nested lists": .array([.array([1, 2]), .array(["a"])]),
        ]
        let yaml = YAMLCodec.emit(m)
        #expect(try YAMLCodec.parse(yaml) == m)
    }

    @Test func emitsReadableOutput() {
        let m: FMMap = ["title": "Meeting notes", "tags": .array(["work", "planning"]), "pinned": false]
        #expect(YAMLCodec.emit(m) == "title: Meeting notes\ntags: [work, planning]\npinned: false\n")
    }

    @Test func emitIsDeterministic() {
        let m: FMMap = ["a": "x", "b": .array([.map(["c": 1])])]
        #expect(YAMLCodec.emit(m) == YAMLCodec.emit(m))
    }
}

@Suite("Record files")
struct RecordFileTests {
    @Test func parsesPlanExampleNote() throws {
        let text = """
        ---
        id: 7C0E4A1B
        type: note
        title: Meeting notes
        created: 2026-12-21T09:14:00Z
        updated: 2026-12-21T10:02:00Z
        folder: 3F2A
        tags: [work, planning]
        pinned: false
        archived: false
        mood: happy
        ---
        # Meeting notes

        Discussed the **launch** plan.

        - [ ] Send follow-up email ^t-91b2
        - [x] Book the room

        """
        let file = try RecordCodec.decodeMarkdown(text)
        let note = Note(file: file, fallbackID: "x")
        #expect(note.id == "7C0E4A1B")
        #expect(note.title == "Meeting notes")
        #expect(note.tags == ["work", "planning"])
        #expect(note.folder == "3F2A")
        #expect(note.created == Timestamp.parse("2026-12-21T09:14:00Z"))
        #expect(note.body.hasPrefix("# Meeting notes\n\nDiscussed"))
        #expect(note.extra["mood"] == "happy")

        // Unknown keys survive a save.
        let again = try RecordCodec.decode(note.encoded(), kind: .note)
        #expect(again["mood"] == "happy")
        #expect(Note(file: again, fallbackID: "x") == note)
    }

    @Test func fileWithoutFrontMatterIsAllBody() throws {
        let file = try RecordCodec.decodeMarkdown("# Shopping\n\n- milk\n")
        let note = Note(file: file, fallbackID: "ABC")
        #expect(note.id == "ABC")
        #expect(note.title == "Shopping")
        #expect(note.body == "# Shopping\n\n- milk\n")
    }

    @Test func toleratesCRLFAndBOM() throws {
        let text = "\u{FEFF}---\r\ntitle: Hi\r\n---\r\nBody\r\n"
        let file = try RecordCodec.decode(Data(text.utf8), kind: .note)
        #expect(file["title"] == "Hi")
        #expect(file.body == "Body\n")
    }

    @Test func unterminatedFrontMatterThrows() {
        #expect(throws: RecordCodec.Error.unterminatedFrontMatter) {
            try RecordCodec.decodeMarkdown("---\ntitle: x\nno end")
        }
    }

    @Test func bodyStartingWithDashesSurvives() throws {
        let note = Note(title: "T", body: "---\nnot front matter\n---\n")
        let back = try Note.decode(note.encoded(), fallbackID: "")
        #expect(back.body == note.body)
    }

    @Test func todoRoundTrip() throws {
        var todo = Todo(title: "Call the bank", priority: .high,
                        start: PlanDate("2026-12-22"), deadline: PlanDate("2026-12-24T17:00"),
                        project: "77AA", tags: ["finance", "#Finance", " admin "],
                        reminders: [.at(PlanDate("2026-12-22T09:00")!), .beforeDeadline("P1D")],
                        body: "Ask about the transfer limit.\n")
        todo.source = TodoSource(note: "7C0E", block: "t-91b2")
        todo.recurrence = .map(["every": "week", "on": .array(["mon", "thu"])])
        #expect(todo.tags == ["finance", "admin"])

        let text = RecordCodec.encodeString(todo.file, kind: .todo)
        #expect(text.contains("deadline: 2026-12-24T17:00\n"))
        #expect(text.contains("start: 2026-12-22\n"))
        #expect(text.contains("source: { note: \"7C0E\", block: t-91b2 }"))
        #expect(text.contains("  - at: 2026-12-22T09:00\n  - before-deadline: P1D\n"))

        let back = try Todo.decode(Data(text.utf8), fallbackID: "")
        #expect(back == todo)
    }

    @Test func todoStatusKeepsCompletedConsistent() {
        var t = Todo(title: "x")
        #expect(t.completed == nil)
        t.setStatus(.done)
        #expect(t.completed != nil)
        t.setStatus(.todo)
        #expect(t.completed == nil)
    }

    @Test func folderAndAreaUseJSON() throws {
        let folder = Folder(name: "Work \"stuff\"", parent: "P1")
        let data = folder.encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasPrefix("{\n  \"id\": "))
        #expect(try Folder.decode(data, fallbackID: "") == folder)

        let area = Area(name: "Personal")
        #expect(try Area.decode(area.encoded(), fallbackID: "") == area)
    }

    @Test func malformedFieldsFallBackToDefaults() throws {
        let text = """
        ---
        status: weird
        priority: urgent
        deadline: next tuesday
        tags: a, b
        pinned: yes
        ---
        """
        let todo = Todo(file: try RecordCodec.decodeMarkdown(text), fallbackID: "F")
        #expect(todo.id == "F")
        #expect(todo.status == .todo)
        #expect(todo.priority == .none)
        #expect(todo.deadline == nil)
        #expect(todo.tags == ["a", "b"])
    }
}

@Suite("Dates")
struct DateTests {
    @Test func planDateParsing() {
        #expect(PlanDate("2026-12-24T17:00")?.description == "2026-12-24T17:00")
        #expect(PlanDate("2026-12-24")?.time == nil)
        #expect(PlanDate("2026-13-01") == nil)
        #expect(PlanDate("2026-12-24 08:30")?.time == LocalTime(hour: 8, minute: 30))
        #expect(PlanDate("2026-12-24")! < PlanDate("2026-12-24T00:00")!)
    }

    @Test func dateOnlyDoesNotDriftAcrossTimeZones() {
        let d = LocalDate("2026-12-21")!
        var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        var la = Calendar(identifier: .gregorian); la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        #expect(LocalDate(d.startOfDay(in: tokyo), calendar: tokyo) == d)
        #expect(LocalDate(d.startOfDay(in: la), calendar: la) == d)
    }

    @Test func timestampRoundTrip() {
        let now = Timestamp.truncated(Date())
        #expect(Timestamp.parse(Timestamp.format(now)) == now)
        #expect(Timestamp.format(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00Z")
        #expect(Timestamp.parse("2026-12-21T09:14:00.123Z") != nil)
        #expect(Timestamp.parse("2026-12-21T10:14:00+01:00") == Timestamp.parse("2026-12-21T09:14:00Z"))
    }
}

@Suite("Fractional index")
struct FractionalIndexTests {
    @Test func betweenIsStrictlyBetween() {
        var keys = FractionalIndex.sequence(5)
        #expect(keys == keys.sorted())
        // Repeatedly insert at the front, the back and in the middle.
        for i in 0..<300 {
            switch i % 3 {
            case 0: keys.insert(FractionalIndex.before(keys.first!), at: 0)
            case 1: keys.append(FractionalIndex.after(keys.last!))
            default:
                let j = keys.count / 2
                keys.insert(FractionalIndex.between(keys[j - 1], keys[j]), at: j)
            }
            #expect(keys == keys.sorted())
            #expect(Set(keys).count == keys.count)
        }
        #expect(keys.allSatisfy { !$0.hasSuffix("0") })
    }

    @Test func adjacentKeys() {
        #expect(FractionalIndex.between("a", "b") > "a")
        #expect(FractionalIndex.between("a", "b") < "b")
        #expect(FractionalIndex.between("a", "a1") > "a")
        #expect(FractionalIndex.between("a", "a1") < "a1")
        #expect(FractionalIndex.before("01") < "01")
    }
}

@Suite("Plain text")
struct PlainTextTests {
    @Test func stripsMarkdown() {
        let md = "# Title\n\nSome **bold** and [a link](https://x.y) and ==hi==.\n\n- [ ] task ^t-1\n> quote\n```\ncode **kept**\n```\n"
        #expect(PlainText.from(markdown: md) == "Title\nSome bold and a link and hi.\ntask\nquote\ncode **kept**")
        #expect(PlainText.preview(markdown: md, title: "Title").hasPrefix("Some bold and a link"))
        // Escapes, single-asterisk emphasis and raw Markdown read as a reader sees them.
        let other = "\\[] buy *milk* 5 \\* 3\n\n![img](a.png) see [[Page|the page]] and <https://x.y> <!-- note -->\n"
        #expect(PlainText.from(markdown: other) == "[] buy milk 5 * 3\nsee the page and https://x.y")
    }
}
