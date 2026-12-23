import Foundation
import NotebookCore
import Testing
@testable import NotebookServices

@Suite("Attachments of locked notes")
struct LockedAttachmentTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "locked-\(UUID().uuidString)", directoryHint: .isDirectory)
    let key = NoteKeyMaterial.random()

    func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: AttachmentFiles.directory(in: root).path(percentEncoded: false))) ?? []).sorted()
    }

    func bytes(_ name: String) throws -> Data { try Data(contentsOf: AttachmentFiles.directory(in: root).appending(path: name)) }

    @Test func thereAndBackAgain() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let picture = Data("a scanned passport".utf8)
        let stored = try AttachmentFiles.store(data: picture, fileExtension: "png", name: nil, in: root)
        let sealed = try AttachmentFiles.seal([stored.fileName, "Missing.png"], with: key, in: root)
        #expect(sealed.count == 1)
        let new = try #require(sealed[stored.fileName])
        #expect(new.hasSuffix(".png.locked"))
        #expect(new.prefix(36) != stored.fileName.prefix(36))
        #expect(try bytes(new).range(of: picture) == nil)
        #expect(try bytes(stored.fileName) == picture, "the original stays until the note points at the copy")
        AttachmentFiles.remove([stored.fileName], in: root)
        #expect(names() == [new])
        #expect(try AttachmentFiles.seal([new], with: key, in: root).isEmpty, "not twice")

        let back = try #require(try AttachmentFiles.unseal([new], with: [key], in: root)[new])
        #expect(back.hasSuffix(".png"))
        #expect(try bytes(back) == picture)
    }

    @Test func theNameIsHiddenToo() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let picked = FileManager.default.temporaryDirectory.appending(path: "Diagnosis.pdf")
        try Data("x".utf8).write(to: picked)
        defer { try? FileManager.default.removeItem(at: picked) }
        let stored = try AttachmentFiles.store(copyOf: picked, in: root, subdirectory: "Health")
        #expect(stored.fileName.hasPrefix("Health/Diagnosis-"))
        // Also one that was moved by hand: it must not stay readable.
        let moved = AttachmentFiles.directory(in: root).appending(path: (stored.fileName as NSString).lastPathComponent)
        try FileManager.default.moveItem(at: AttachmentFiles.directory(in: root).appending(path: stored.fileName), to: moved)

        let new = try #require(try AttachmentFiles.seal([stored.fileName], with: key, in: root, subdirectory: "Health")[stored.fileName])
        AttachmentFiles.remove([stored.fileName], in: root)
        #expect(AttachmentFiles.all(in: root) == [new])
        #expect(new.hasPrefix("Health/") && !new.contains("Diagnosis") && new.hasSuffix(".pdf.locked"))
        let added = try AttachmentFiles.store(copyOf: picked, in: root, subdirectory: "Health", sealedWith: key)
        #expect(!added.fileName.contains("Diagnosis"))

        let back = try AttachmentFiles.unseal([new], with: [key], in: root, subdirectory: "Health", shownNames: [new: "Diagnosis.pdf"])
        #expect(try #require(back[new]).hasPrefix("Health/Diagnosis-"))
    }

    @Test func aFailureLeavesNothingBehind() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try AttachmentFiles.store(data: Data([1]), fileExtension: "png", name: nil, in: root, sealedWith: key)
        #expect(throws: (any Error).self) { try AttachmentFiles.unseal([a.fileName], with: [.random()], in: root) }
        #expect(names() == [a.fileName])
    }

    @Test func addedToALockedNote() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let picked = FileManager.default.temporaryDirectory.appending(path: "Contract \(UUID().uuidString).pdf")
        try Data("terms".utf8).write(to: picked)
        defer { try? FileManager.default.removeItem(at: picked) }
        let stored = try AttachmentFiles.store(copyOf: picked, in: root, sealedWith: key)
        #expect(stored.displayName == picked.lastPathComponent)
        #expect(!stored.isImage)
        #expect(try bytes(stored.fileName).range(of: Data("terms".utf8)) == nil)
        let image = try AttachmentFiles.store(data: Data([1]), fileExtension: "jpg", name: nil, in: root, sealedWith: key)
        #expect(image.isImage)

        let copy = try AttachmentFiles.openedCopy(of: AttachmentFiles.directory(in: root).appending(path: stored.fileName), with: [key])
        #expect(copy.pathExtension == "pdf")
        #expect(try Data(contentsOf: copy) == Data("terms".utf8))
        #expect(throws: NoteLockError.locked) { try AttachmentFiles.open(try bytes(stored.fileName), with: []) }
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    @Test func aTidyCopyLeavesThemOut() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = try AttachmentFiles.store(data: Data([1]), fileExtension: "png", name: nil, in: root)
        _ = try AttachmentFiles.store(data: Data([2]), fileExtension: "png", name: nil, in: root, sealedWith: key)
        let out = try ExportWriter.write([], named: "Out", in: root, attachmentsFrom: root)
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.appending(path: "Attachments").path(percentEncoded: false)) == [plain.fileName])
    }
}
