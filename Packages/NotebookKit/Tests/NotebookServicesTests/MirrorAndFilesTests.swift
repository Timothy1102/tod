import Foundation
import Testing
@testable import NotebookCore
@testable import NotebookServices
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@Suite("Backup mirror")
struct FolderMirrorTests {
    let fm = FileManager.default

    func temp(_ name: String) throws -> URL {
        let u = fm.temporaryDirectory.appending(path: "mirror-\(UUID().uuidString)/\(name)", directoryHint: .isDirectory)
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func write(_ text: String, _ root: URL, _ path: String) throws {
        let u = root.appending(path: path)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }

    func read(_ root: URL, _ path: String) -> String? {
        (try? Data(contentsOf: root.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
    }

    func makeSource() throws -> URL {
        let src = try temp("Notebook")
        try write("{\"format\":1}", src, "notebook.json")
        try write("note a", src, "notes/a.md")
        try write("todo b", src, "todos/b.md")
        try write("{}", src, "meta/folders/f.json")
        try write("hidden", src, ".DS_Store")
        return src
    }

    @Test func copiesThenOnlyWhatChanged() throws {
        let src = try makeSource()
        let drive = try temp("My Drive")
        let dst = FolderMirror.destination(in: drive, for: src)
        #expect(dst.lastPathComponent == "Notebook")
        let mirror = FolderMirror(source: src, destination: dst, coordinated: false)

        let first = try mirror.run()
        #expect(first.copied == 4 && first.removed == 0 && first.failures.isEmpty)
        #expect(read(dst, "notes/a.md") == "note a")
        #expect(read(dst, "meta/folders/f.json") == "{}")
        #expect(read(dst, ".DS_Store") == nil)
        #expect(fm.fileExists(atPath: dst.appending(path: FolderMirror.markerName).path))

        let second = try mirror.run()
        #expect(second.copied == 0 && second.unchanged == 4)

        try write("note a, edited", src, "notes/a.md")
        try fm.removeItem(at: src.appending(path: "todos/b.md"))
        try write("new", src, "notes/c.md")
        let third = try mirror.run()
        #expect(third.copied == 2 && third.removed == 1 && third.unchanged == 2)
        #expect(read(dst, "notes/a.md") == "note a, edited")
        #expect(read(dst, "todos/b.md") == nil)
        #expect(fm.fileExists(atPath: dst.appending(path: "todos").path) == false)
    }

    @Test func refusesUnavailableSourceAndForeignFolders() throws {
        let src = try makeSource()
        let drive = try temp("My Drive")
        let dst = FolderMirror.destination(in: drive, for: src)
        try write("my own file", dst, "important.doc")
        #expect(throws: FolderMirror.Error.destinationNotEmpty("Notebook")) {
            try FolderMirror(source: src, destination: dst, coordinated: false).run()
        }
        #expect(read(dst, "important.doc") == "my own file")

        // A mirror that exists, then the source disappears (iCloud not available): nothing is touched.
        let dst2 = drive.appending(path: "Other")
        _ = try FolderMirror(source: src, destination: dst2, coordinated: false).run()
        try fm.removeItem(at: src.appending(path: "notebook.json"))
        #expect(throws: FolderMirror.Error.sourceNotNotebook) {
            try FolderMirror(source: src, destination: dst2, coordinated: false).run()
        }
        #expect(read(dst2, "notes/a.md") == "note a")

        #expect(throws: FolderMirror.Error.overlapping) {
            try write("{}", src, "notebook.json")
            try FolderMirror(source: src, destination: src.appending(path: "backup"), coordinated: false).run()
        }
    }

    @Test func holdsBackMassDeletion() throws {
        let src = try makeSource()
        for i in 0..<30 { try write("n\(i)", src, "notes/n\(i).md") }
        let dst = try temp("Drive").appending(path: "Notebook")
        var mirror = FolderMirror(source: src, destination: dst, coordinated: false)
        mirror.massDeletionLimit = 10
        _ = try mirror.run()
        try fm.removeItem(at: src.appending(path: "notes"))

        let held = try mirror.run()
        #expect(held.heldBackDeletions == 31 && held.removed == 0)
        #expect(read(dst, "notes/n1.md") == "n1")

        let allowed = try mirror.run(allowMassDeletion: true)
        #expect(allowed.removed == 31)
        #expect(read(dst, "notes/n1.md") == nil)
    }
}

@Suite("Export and import files")
struct ExportImportFileTests {
    let fm = FileManager.default

    func temp() throws -> URL {
        let u = fm.temporaryDirectory.appending(path: "files-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func writerCreatesAUniqueFolderAndCopiesAttachments() throws {
        let parent = try temp()
        let sync = try temp()
        try fm.createDirectory(at: sync.appending(path: "attachments"), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: sync.appending(path: "attachments/abc.png"))

        let files = [ExportedFile(path: "Notes/Work/A.md", data: Data("# A\n".utf8)), ExportedFile(path: "Todos.md", data: Data("x".utf8))]
        let first = try ExportWriter.write(files, named: "Notebook Export 2026-12-21", in: parent, attachmentsFrom: sync)
        let second = try ExportWriter.write(files, named: "Notebook Export 2026-12-21", in: parent)
        #expect(first.lastPathComponent == "Notebook Export 2026-12-21")
        #expect(second.lastPathComponent == "Notebook Export 2026-12-21 2")
        #expect(try String(contentsOf: first.appending(path: "Notes/Work/A.md"), encoding: .utf8) == "# A\n")
        #expect(fm.fileExists(atPath: first.appending(path: "Attachments/abc.png").path))
        #expect(!fm.fileExists(atPath: second.appending(path: "Attachments").path))
    }

    @Test func readerWalksFoldersAndRefusesNotebookFolders() throws {
        let root = try temp().appending(path: "Vault")
        try fm.createDirectory(at: root.appending(path: "Sub/.hidden"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appending(path: ".obsidian"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: root.appending(path: "A.md"))
        try Data("b".utf8).write(to: root.appending(path: "Sub/B.markdown"))
        try Data("h".utf8).write(to: root.appending(path: "Sub/.hidden/H.md"))
        try Data("o".utf8).write(to: root.appending(path: ".obsidian/O.md"))
        try Data("x".utf8).write(to: root.appending(path: "Sub/image.png"))

        let (name, sources) = try MarkdownFileReader.read(root, syncFolder: nil)
        #expect(name == "Vault")
        #expect(sources.map(\.path).sorted() == ["A.md", "Sub/B.markdown"])
        #expect(sources.first { $0.path == "A.md" }?.modified != nil)

        let (single, one) = try MarkdownFileReader.read(root.appending(path: "A.md"), syncFolder: nil)
        #expect(single == nil && one.map(\.path) == ["A.md"])

        #expect(throws: MarkdownFileReader.Error.insideSyncFolder) {
            try MarkdownFileReader.read(root.appending(path: "Sub"), syncFolder: root)
        }
        try Data("{}".utf8).write(to: root.appending(path: "notebook.json"))
        try fm.createDirectory(at: root.appending(path: "notes"), withIntermediateDirectories: true)
        #expect(throws: MarkdownFileReader.Error.isNotebookFolder) {
            try MarkdownFileReader.read(root, syncFolder: nil)
        }
    }
}

#if os(macOS)
@MainActor
@Suite("PDF export")
struct NotePDFTests {
    @Test func makesAPaginatedPDF() throws {
        let long = (1...120).map { "Paragraph \($0) with **bold** text that goes on for a while to fill the line." }.joined(separator: "\n\n")
        let data = try NotePDF.data(title: "Long note", markdown: "- [ ] a task\n\n" + long)
        #expect(data.starts(with: Array("%PDF".utf8)))
        let doc = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(doc.numberOfPages >= 3)
        let page = try #require(doc.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        #expect(box.width > 590 && box.width < 615)
    }
}
#endif

@Suite("Attachment files")
struct AttachmentFilesTests {
    @Test func storeAndResolve() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "att-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try AttachmentFiles.store(data: Data([1, 2, 3]), fileExtension: "PNG", name: nil, in: root)
        #expect(image.isImage)
        #expect(image.fileName.hasSuffix(".png"))
        #expect(image.block == .image(source: "../attachments/\(image.fileName)", alt: ""))
        let url = try #require(AttachmentFiles.url(forSource: AttachmentPath.source(fileName: image.fileName), in: root))
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))

        let src = root.appending(path: "Report final.pdf")
        try Data("pdf".utf8).write(to: src)
        let file = try AttachmentFiles.store(copyOf: src, in: root)
        #expect(!file.isImage)
        #expect(file.displayName == "Report final.pdf")
        #expect(file.block == .file(source: "../attachments/\(file.fileName)", name: "Report final.pdf"))

        #expect(AttachmentFiles.unreferenced(in: root, bodies: ["![](../attachments/\(image.fileName))"]) == [file.fileName])
        #expect(AttachmentFiles.url(forSource: "https://x.y/a.png", in: root) == nil)
    }

    @Test func filesLieWhereTheyBelong() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "att-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = AttachmentFiles.directory(in: root)
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: dir.appending(path: path).path(percentEncoded: false)) }

        let picture = try AttachmentFiles.store(data: Data([1]), fileExtension: "png", name: nil, in: root, subdirectory: "Work/Trip")
        #expect(picture.fileName.hasPrefix("Work/Trip/\(LocalDate(.now))-"))
        let src = root.appending(path: "Report final.pdf")
        try Data([2]).write(to: src)
        // The same directory, however it is written: the iPhone tells upper and lower case apart.
        let report = try AttachmentFiles.store(copyOf: src, in: root, subdirectory: "work/TRIP")
        #expect(report.fileName.hasPrefix("Work/Trip/Report-final-"))
        #expect(report.displayName == "Report final.pdf")
        #expect(AttachmentFiles.all(in: root) == [picture.fileName, report.fileName].sorted())
        #expect(AttachmentFiles.unreferenced(in: root, bodies: ["![](../attachments/\(picture.fileName))"]) == [report.fileName])

        // A tidy export keeps the directories, so that its links fit.
        let out = try ExportWriter.write([], named: "Out", in: root, attachmentsFrom: root)
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "Attachments/\(report.fileName)").path(percentEncoded: false)))

        // Moved in Finder: the link still finds it.
        let moved = "Elsewhere/" + (report.fileName as NSString).lastPathComponent
        try FileManager.default.createDirectory(at: dir.appending(path: "Elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: dir.appending(path: report.fileName), to: dir.appending(path: moved))
        let url = try #require(AttachmentFiles.url(forSource: AttachmentPath.source(fileName: report.fileName), in: root))
        #expect(try Data(contentsOf: url) == Data([2]))

        // A note's directory goes with its last file, the notebook's stays.
        AttachmentFiles.remove([picture.fileName, report.fileName, "../Report final.pdf"], in: root)
        #expect(!exists("Work/Trip") && !exists("Elsewhere") && exists("Work"))
        #expect(FileManager.default.fileExists(atPath: src.path(percentEncoded: false)))
    }
}
