import Foundation
import NotebookCore
import SwiftData

// Export and import read and write through the index, so they include edits not yet written to the
// folder, and imported notes sync like any other new note.

extension IndexStore {
    /// Every record of a kind, including those in Recently Deleted.
    public func allRecords<R: NotebookRecord>(_ type: R.Type) throws -> [R] {
        let kind = R.kind.rawValue
        return try context.fetch(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.kindRaw == kind }))
            .compactMap { try? R.decode($0.content, fallbackID: $0.recordID) }
    }

    /// The tidy export of everything not in Recently Deleted (`TidyExport`). Locked notes are left out: a copy
    /// anyone can read is what they are locked against.
    public func tidyExportFiles() throws -> [ExportedFile] {
        TidyExport.files(
            notes: try allRecords(Note.self).filter { !$0.isLocked }, todos: try allRecords(Todo.self), projects: try allRecords(Project.self),
            folders: try allRecords(Folder.self), areas: try allRecords(Area.self)
        )
    }

    /// The plan for importing files: one new top-level folder (placed after the existing ones) for a folder.
    public func importPlan(_ sources: [MarkdownImport.Source], rootName: String?, now: Date = .now) throws -> MarkdownImport.Plan {
        MarkdownImport.plan(sources, rootName: rootName, rootOrder: try orderAfterLast(FolderItem.self, key: \.order), now: now)
    }

    /// Saves the folders and notes of an import plan.
    public func apply(_ plan: MarkdownImport.Plan, now: Date = .now) throws {
        for folder in plan.folders { try save(folder, now: now) }
        // `save` stamps `updated`; imported notes keep the dates they had.
        for note in plan.notes { try saveKeepingDates(note) }
    }

    /// Like `save`, but keeps `updated` as it is (imports keep the original modification date).
    func saveKeepingDates<R: NotebookRecord>(_ record: R) throws {
        try save(record, now: record.updated)
    }
}
