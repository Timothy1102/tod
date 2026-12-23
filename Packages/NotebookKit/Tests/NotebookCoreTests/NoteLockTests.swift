import Foundation
import Testing
@testable import NotebookCore

@Suite("Locked notes: format and merging")
struct NoteLockTests {
    let key = NoteKeyMaterial.random()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: ["", "PIN 4711\n", "# Título ✓\n\n- [ ] xin chào ^t-1\n```\ncode\n```\n", String(repeating: "long line ", count: 5000)])
    func textSurvivesTheFile(text: String) throws {
        let body = try LockedText.seal(text, with: key)
        #expect(LockedText.isLocked(body))
        #expect(LockedText.keyID(of: body) == key.id)
        if !text.isEmpty { #expect(!body.contains(text.prefix(8))) }
        let note = Note(title: "Bank", body: body, now: t0)
        let read = try Note.decode(note.encoded(), fallbackID: "")
        #expect(read == note)
        #expect(read.isLocked)
        #expect(try LockedText.open(read.body, with: key) == text)
        // Files edited elsewhere can come back with other line ends.
        let windows = Data(String(decoding: note.encoded(), as: UTF8.self).replacingOccurrences(of: "\n", with: "\r\n").utf8)
        #expect(try LockedText.open(Note.decode(windows, fallbackID: "").body, with: key) == text)
    }

    @Test func sameTextLooksDifferentEachTime() throws {
        #expect(try LockedText.seal("x", with: key) != LockedText.seal("x", with: key))
    }

    @Test func anotherKeyOrAChangedFileOpensNothing() throws {
        let body = try LockedText.seal("secret", with: key)
        #expect(throws: NoteLockError.otherPassword) { try LockedText.open(body, with: .random()) }
        #expect(throws: NoteLockError.damaged) { try LockedText.open(body, with: .random(id: key.id)) }
        var data = try SealedData.seal(Data("secret".utf8), with: key)
        data[data.count - 1] ^= 1
        #expect(throws: NoteLockError.damaged) { try SealedData.open(data, with: key) }
        #expect(SealedData.keyID(of: Data("TODLOCK1".utf8)) == nil)
        #expect(SealedData.keyID(of: Data("TODLOCK1\u{5}ab".utf8)) == nil)
        #expect(!LockedText.isLocked("Ordinary text\n"))
    }

    @Test func passwordOpensTheKeyAndCanBeChanged() throws {
        var record = try NoteKey(key, password: "correct horse", iterations: 1000, now: t0)
        let read = try NoteKey.decode(record.encoded(), fallbackID: "")
        #expect(read == record)
        #expect(!String(decoding: record.encoded(), as: UTF8.self).contains(key.data.base64EncodedString()))
        #expect(try read.open(password: "correct horse") == key)
        #expect(throws: NoteLockError.wrongPassword) { try read.open(password: "Correct horse") }
        #expect(throws: NoteLockError.wrongPassword) { try read.open(password: "") }

        try record.setPassword("new one", for: key, iterations: 1000)
        #expect(try record.open(password: "new one") == key)
        #expect(throws: NoteLockError.wrongPassword) { try record.open(password: "correct horse") }
    }

    @Test func accentsMatchHoweverTheyWereTyped() throws {
        let record = try NoteKey(key, password: "mật khẩu", iterations: 1000)
        #expect(try record.open(password: "mật khẩu".decomposedStringWithCanonicalMapping) == key)
    }

    @Test func aDamagedKeyFileIsNotAWrongPassword() throws {
        var record = try NoteKey(key, password: "x", iterations: 1000)
        record.lock["iterations"] = .int(2_000_000_000)
        #expect(throws: NoteLockError.damaged) { try record.open(password: "x") }
        record.lock = FMMap()
        #expect(throws: NoteLockError.damaged) { try record.open(password: "x") }
    }

    /// Locked on one device while the other one, offline, went on writing.
    @Test(arguments: [true, false], [true, false])
    func theLockedSideWinsAConflict(lockIsNewer: Bool, hasBase: Bool) throws {
        let base = Note(id: "N", title: "Bank", body: "PIN\n", now: t0)
        var locked = base
        locked.body = try LockedText.seal(base.body, with: key)
        locked.touch(t0 + (lockIsNewer ? 20 : 10))
        var edited = base
        edited.body = "PIN 4711\n"
        edited.tags = ["money"]
        edited.touch(t0 + (lockIsNewer ? 10 : 20))
        for (local, remote) in [(locked, edited), (edited, locked)] {
            let r = RecordMerge.merge(base: hasBase ? base.file : nil, local: local.file, remote: remote.file, kind: .note)
            #expect(r.merged.body == locked.body)
            #expect(r.loser?.body == edited.body)
            if hasBase { #expect(Note(file: r.merged, fallbackID: "").tags == ["money"]) }
        }
    }

    @Test func aNewPasswordIsMergedAsOnePiece() throws {
        let base = try NoteKey(key, password: "old", iterations: 1000, now: t0)
        var a = base, b = base
        try a.setPassword("a", for: key, iterations: 1000)
        a.touch(t0 + 10)
        try b.setPassword("b", for: key, iterations: 2000)
        b.touch(t0 + 20)
        let merged = NoteKey(file: RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .key).merged, fallbackID: "")
        #expect(try merged.open(password: "b") == key)
    }

    @Test func attachmentLinksAreRenamed() {
        let md = "![](../attachments/A.png)\n[Plan b.pdf](../attachments/B.pdf) and [web](https://x.y/attachments/A.png)\n"
        let new = AttachmentPath.renaming(["A.png": "C.png.locked"], inMarkdown: md)
        #expect(new == "![](../attachments/C.png.locked)\n[Plan b.pdf](../attachments/B.pdf) and [web](https://x.y/attachments/A.png)\n")
        #expect(AttachmentPath.isImage(fileName: "C.png.locked"))
        #expect(AttachmentPath.openedName("C.png.locked") == "C.png")
    }
}
