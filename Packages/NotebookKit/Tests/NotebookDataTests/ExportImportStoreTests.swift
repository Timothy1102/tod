import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData

/// Phase 7: tidy export and Markdown import through the index.
@MainActor
@Suite("Export and import through the index")
struct ExportImportStoreTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "test-\(UUID().uuidString)", inMemory: true))
    }

    @Test func importAddsDirtyFoldersAndNotesAfterExistingFolders() throws {
        let store = try makeStore()
        try store.save(Folder(name: "Existing", order: "x"), now: t0)
        let sources = [
            MarkdownImport.Source(path: "Sub/A.md", data: Data("# A\n\nbody\n".utf8), created: t0 - 2000, modified: t0 - 1000),
            MarkdownImport.Source(path: "B.md", data: Data("b\n".utf8)),
        ]
        let plan = try store.importPlan(sources, rootName: "Vault", now: t0)
        try store.apply(plan, now: t0)

        let root = try #require(plan.folders.first)
        #expect(root.order > "x")
        #expect(try store.allRecords(Folder.self).count == 3)
        let a = try #require(try store.allRecords(Note.self).first { $0.title == "A" })
        #expect(a.body == "body\n")
        #expect(a.updated == t0 - 1000) // the file's own date, not the import time
        #expect(store.dirtyCount == 5)
        #expect(try store.noteIDs(inFolderTree: root.id).count == 2)
    }

    @Test func tidyExportUsesCurrentIndexAndSkipsTrash() throws {
        let store = try makeStore()
        try store.save(Note(title: "Kept", body: "x\n"), now: t0)
        let gone = Note(title: "Gone")
        try store.save(gone, now: t0)
        try store.trash(Note.self, id: gone.id, now: t0)
        try store.save(Todo(title: "Loose"), now: t0)
        let paths = try store.tidyExportFiles().map(\.path).sorted()
        #expect(paths == ["Notes/Kept.md", "Todos.md"])
    }
}
