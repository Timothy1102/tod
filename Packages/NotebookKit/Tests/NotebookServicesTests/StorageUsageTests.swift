import Foundation
import Testing
@testable import NotebookServices

@Suite("Storage usage")
struct StorageUsageTests {
    private func temp() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: "storage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func write(_ bytes: Int, _ root: URL, _ path: String) throws {
        let u = root.appending(path: path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: u)
    }

    @Test func addsUpTheFolderByKind() throws {
        let folder = try temp()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(100, folder, "notes/a.md")
        try write(50, folder, "notes/b.md")
        try write(30, folder, "todos/c.md")
        try write(5000, folder, "attachments/d.png")
        try write(7, folder, "meta/folders/e.json")
        try write(3, folder, "notebook.json")

        let usage = StorageUsage.measure(folder: folder, local: [])
        #expect(usage.notes == 150)
        #expect(usage.todos == 30)
        #expect(usage.attachments == 5000)
        #expect(usage.other == 10)
        #expect(usage.onDevice == 0 && usage.inCloudOnly == 0)
        #expect(usage.total == 5190)
    }

    @Test func countsLocalFilesOnce() throws {
        let root = try temp()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(1000, root, "Index.store")
        try write(200, root, "Index.store-wal")
        try write(40, root, ".Index_SUPPORT/_EXTERNAL_DATA/x")
        try write(9, root, "Index-Debug.store")
        try write(6, root, "support/state.json")

        let database = StorageUsage.databaseFiles(root.appending(path: "Index.store"))
        // The -shm file is missing, and another app's store beside it is not ours.
        #expect(StorageUsage.measure(folder: nil, local: database + [root.appending(path: "support")]).onDevice == 1246)
        // On the iPhone the database is inside the App Group directory, which is counted too.
        let everything = StorageUsage.measure(folder: nil, local: database + [root.appending(path: "support", directoryHint: .isDirectory), root])
        #expect(everything.onDevice == 1255 && everything.total == 1255)
    }

    @Test func nothingThereIsZero() {
        let missing = URL(filePath: "/nonexistent-\(UUID().uuidString)")
        #expect(StorageUsage.measure(folder: missing, local: [missing]) == StorageUsage())
    }
}
