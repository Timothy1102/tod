import Foundation
import Testing
@testable import NotebookCore

@Suite("Three-way merge")
struct MergeTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func todo() -> Todo { Todo(id: "T", title: "Call the bank", body: "Notes\n", now: t0) }

    @Test func differentFieldsBothSurvive() {
        let base = todo()
        var mac = base; mac.deadline = PlanDate("2026-12-24"); mac.touch(t0 + 10)
        var phone = base; phone.title = "Call the bank about limits"; phone.touch(t0 + 20)

        let r = RecordMerge.merge(base: base.file, local: mac.file, remote: phone.file, kind: .todo)
        let merged = Todo(file: r.merged, fallbackID: "")
        #expect(merged.deadline == PlanDate("2026-12-24"))
        #expect(merged.title == "Call the bank about limits")
        #expect(merged.updated == t0 + 20)
        #expect(!r.hadConflict)
        #expect(r.loser == nil)
    }

    @Test func sameFieldNewerWins() {
        let base = todo()
        var a = base; a.title = "A"; a.touch(t0 + 10)
        var b = base; b.title = "B"; b.touch(t0 + 20)
        let r1 = RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo)
        let r2 = RecordMerge.merge(base: base.file, local: b.file, remote: a.file, kind: .todo)
        #expect(Todo(file: r1.merged, fallbackID: "").title == "B")
        #expect(r1.merged == r2.merged, "merge must not depend on which device runs it")
        #expect(r1.conflictedKeys == ["title"])
    }

    @Test func tieIsDeterministic() {
        let base = todo()
        var a = base; a.title = "A"; a.touch(t0 + 10)
        var b = base; b.title = "B"; b.touch(t0 + 10)
        let r1 = RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo)
        let r2 = RecordMerge.merge(base: base.file, local: b.file, remote: a.file, kind: .todo)
        #expect(r1.merged == r2.merged)
    }

    @Test func bothEditedBodyNewerWinsLoserKept() {
        let base = todo()
        var a = base; a.body = "Mac text\n"; a.touch(t0 + 10)
        var b = base; b.body = "Phone text\n"; b.touch(t0 + 20)
        let r = RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo)
        #expect(r.merged.body == "Phone text\n")
        #expect(r.loser?.body == "Mac text\n")
        #expect(r.conflictedKeys.contains("body"))
    }

    @Test func oneSideBodyEditWins() {
        let base = todo()
        var a = base; a.body = "Edited\n"; a.touch(t0 + 10)
        var b = base; b.priority = .high; b.touch(t0 + 20)
        let r = RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo)
        let m = Todo(file: r.merged, fallbackID: "")
        #expect(m.body == "Edited\n")
        #expect(m.priority == .high)
        #expect(r.loser == nil)
    }

    @Test func deleteOnOneSideEditOnOther() {
        let base = todo()
        var a = base; a.deleted = t0 + 10; a.touch(t0 + 10)
        var b = base; b.title = "Renamed"; b.touch(t0 + 20)
        let m = Todo(file: RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo).merged, fallbackID: "")
        // Nothing lost: it is in the trash, with the new title.
        #expect(m.deleted == t0 + 10)
        #expect(m.title == "Renamed")
    }

    @Test func unknownKeysMerge() {
        var base = todo().file
        base["custom"] = "x"
        var a = base; a["custom"] = "y"
        var b = base; b["other"] = "z"
        let r = RecordMerge.merge(base: base, local: a, remote: b, kind: .todo)
        #expect(r.merged["custom"] == "y")
        #expect(r.merged["other"] == "z")
    }

    @Test func noBaseNewerWholeRecordWins() {
        var a = todo(); a.title = "A"; a.touch(t0 + 30)
        var b = todo(); b.title = "B"; b.touch(t0 + 20)
        let r = RecordMerge.merge(base: nil, local: a.file, remote: b.file, kind: .todo)
        #expect(r.merged == a.file)
        #expect(r.loser == b.file)
    }
}
