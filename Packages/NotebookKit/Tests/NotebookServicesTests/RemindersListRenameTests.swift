import Foundation
import Testing
@testable import NotebookServices

@Suite("Reminders list after the app's rename")
@MainActor
struct RemindersListRenameTests {
    let old = "remindersMirror.calendar.Notebook", new = "remindersMirror.calendar.Tod"

    func withDefaults(_ body: (UserDefaults) -> Void) throws {
        let suite = "rename-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    @Test("The saved list and its bookkeeping move to the new name")
    func moves() throws {
        try withDefaults { d in
            d.set("list-1", forKey: old)
            d.set("list-1", forKey: old + ".seen")
            RemindersMirror.moveSavedList(from: "Notebook", to: "Tod", in: d)
            #expect(d.string(forKey: new) == "list-1")
            #expect(d.string(forKey: new + ".seen") == "list-1")
            #expect(d.string(forKey: old) == nil)
            #expect(d.string(forKey: old + ".seen") == nil)
        }
    }

    @Test("A list already saved under the new name wins, and nothing saved stays nothing")
    func keepsNew() throws {
        try withDefaults { d in
            RemindersMirror.moveSavedList(from: "Notebook", to: "Tod", in: d)
            #expect(d.string(forKey: new) == nil)
            d.set("list-1", forKey: old)
            d.set("list-2", forKey: new)
            RemindersMirror.moveSavedList(from: "Notebook", to: "Tod", in: d)
            #expect(d.string(forKey: new) == "list-2")
        }
    }
}
