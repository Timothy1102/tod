import Foundation
import NotebookCore

/// Attachment files in the sync folder (`attachments/<Notebook>/<Note title>/<name>-<random>.<ext>`, see
/// `AttachmentPath`): written once, never changed, so two devices never write the same file and nothing can
/// conflict (PLAN.md 6.1).
public enum AttachmentFiles {
    public struct Stored: Sendable, Equatable {
        /// The path in `attachments/`.
        public var fileName: String
        /// What to show for a file (its original name).
        public var displayName: String
        public var isImage: Bool

        /// The block that shows it in a note.
        public var block: Block.Kind {
            let source = AttachmentPath.source(fileName: fileName)
            return isImage ? .image(source: source, alt: "") : .file(source: source, name: displayName)
        }
    }

    public enum Error: LocalizedError {
        case tooLarge(Int)
        case notDownloaded
        case notVerified

        public var errorDescription: String? {
            switch self {
            case .tooLarge(let mb): String(localized: "The file is larger than \(mb) MB. Attachments are kept in your iCloud Drive, so very large files are better linked than attached.")
            case .notDownloaded: String(localized: "A picture or file of the note can’t be read right now. If it is still in iCloud, open the note, wait until everything in it shows, and try again.")
            case .notVerified: String(localized: "A picture or file of the note could not be written to the folder. Nothing was changed.")
            }
        }
    }

    /// Larger files are refused: every device downloads every attachment.
    public static let maximumBytes = 200 * 1024 * 1024

    public static func directory(in root: URL) -> URL {
        root.appending(path: AttachmentPath.directory, directoryHint: .isDirectory)
    }

    /// The file a note's link points at, if it is in `attachments/`.
    public static func url(forSource source: String, in root: URL) -> URL? {
        AttachmentPath.fileName(fromSource: source).map { locate($0, in: root) }
    }

    /// Where a file is: at its path, or in another directory of `attachments/` if someone tidied up in Finder, or
    /// iCloud renamed a directory that two devices made at the same time.
    static func locate(_ fileName: String, in root: URL) -> URL {
        let linked = directory(in: root).appending(path: fileName, directoryHint: .notDirectory)
        guard !exists(linked), AttachmentPath.hasUniqueName(fileName) else { return linked }
        let name = linked.lastPathComponent
        let found = all(in: root).filter { ($0 as NSString).lastPathComponent == name }
        return found.count == 1 ? directory(in: root).appending(path: found[0], directoryHint: .notDirectory) : linked
    }

    /// The paths in `attachments/` of all files, also those in iCloud only.
    static func all(in root: URL) -> [String] {
        let files = FileManager.default.enumerator(atPath: directory(in: root).path(percentEncoded: false))
        var out: [String] = []
        while let path = files?.nextObject() as? String {
            guard files?.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
            var name = (path as NSString).lastPathComponent
            if name.hasPrefix(".") {
                guard name.hasSuffix(".icloud") else { continue }
                name = String(name.dropFirst().dropLast(".icloud".count))
            }
            let parent = (path as NSString).deletingLastPathComponent
            out.append(parent.isEmpty ? name : parent + "/" + name)
        }
        return out.sorted()
    }

    /// The directory as it is already spelled on disk: "work" and "Work" are one on the Mac but two on the iPhone.
    private static func spelled(_ path: String, in root: URL) -> String {
        var parts: [String] = []
        for part in path.split(separator: "/").map(String.init) {
            let here = directory(in: root).appending(path: parts.joined(separator: "/"), directoryHint: .isDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: here.path(percentEncoded: false))) ?? []
            parts.append(names.contains(part) ? part : names.sorted().first { $0.caseInsensitiveCompare(part) == .orderedSame } ?? part)
        }
        return parts.joined(separator: "/")
    }

    private static func path(_ name: String, in subdirectory: String, of root: URL) -> String {
        subdirectory.isEmpty ? name : spelled(subdirectory, in: root) + "/" + name
    }

    /// Writes bytes (a pasted or photographed image) as a new attachment. Call off the main thread.
    /// - Parameters:
    ///   - subdirectory: where in `attachments/` (`IndexStore.attachmentDirectory(ofNote:)`).
    ///   - key: of the locked note it is for; the file is encrypted with it, and its name says nothing.
    public static func store(data: Data, fileExtension: String, name: String?, in root: URL, subdirectory: String = "", sealedWith key: NoteKeyMaterial? = nil) throws -> Stored {
        guard data.count <= maximumBytes else { throw Error.tooLarge(maximumBytes / 1024 / 1024) }
        var newName = AttachmentPath.newFileName(name.map(stem) ?? LocalDate(.now).description, extension: fileExtension), data = data
        if let key {
            newName = AttachmentPath.newLockedFileName(extension: fileExtension)
            data = try SealedData.seal(data, with: key)
        }
        let fileName = path(newName, in: subdirectory, of: root)
        try write(fileName, in: root) { try data.write(to: $0, options: .withoutOverwriting) }
        let shown = name ?? (fileExtension.isEmpty ? newName : "\(String(localized: "Attachment")).\(fileExtension)")
        return Stored(fileName: fileName, displayName: shown, isImage: AttachmentPath.isImage(fileName: fileName))
    }

    /// Copies a file in as a new attachment, keeping its extension; its name is what the note shows.
    /// - Parameters: as for `store(data:…)`.
    public static func store(copyOf source: URL, in root: URL, subdirectory: String = "", sealedWith key: NoteKeyMaterial? = nil) throws -> Stored {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maximumBytes else { throw Error.tooLarge(maximumBytes / 1024 / 1024) }
        if let key {
            return try store(data: try read(source), fileExtension: source.pathExtension, name: source.lastPathComponent, in: root, subdirectory: subdirectory, sealedWith: key)
        }
        let fileName = path(AttachmentPath.newFileName(stem(source.lastPathComponent), extension: source.pathExtension), in: subdirectory, of: root)
        var readError: NSError?
        var thrown: Swift.Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: source, options: [.withoutChanges], error: &readError) { from in
            do {
                try write(fileName, in: root) { try FileManager.default.copyItem(at: from, to: $0) }
            } catch {
                thrown = error
            }
        }
        if let error = readError ?? thrown { throw error }
        return Stored(fileName: fileName, displayName: source.lastPathComponent, isImage: AttachmentPath.isImage(fileName: fileName))
    }

    private static func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }

    private static func write(_ fileName: String, in root: URL, _ body: (URL) throws -> Void) throws {
        let target = directory(in: root).appending(path: fileName, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var error: NSError?
        var thrown: Swift.Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: target, options: [], error: &error) { u in
            do { try body(u) } catch { thrown = error }
        }
        if let e = error ?? thrown { throw e }
    }

    private static func read(_ file: URL) throws -> Data {
        var error: NSError?
        var result: Result<Data, Swift.Error> = .failure(Error.notDownloaded)
        // Waits for iCloud to download the file, if it has to.
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [], error: &error) { u in result = Result { try Data(contentsOf: u) } }
        if let error { throw error }
        return try result.get()
    }

    // MARK: Locked notes

    /// Writes encrypted copies of attachments, for a note that is being locked: old name → new name. The originals stay
    /// until the note points at the copies (`remove`). Files that don't exist are left out. Call off the main thread.
    public static func seal(_ names: Set<String>, with key: NoteKeyMaterial, in root: URL, subdirectory: String = "") throws -> [String: String] {
        try convert(names.filter { !AttachmentPath.isLocked(fileName: $0) }, in: root) { name, data in
            let new = AttachmentPath.newLockedFileName(extension: (name as NSString).pathExtension)
            return (path(new, in: subdirectory, of: root), try SealedData.seal(data, with: key))
        } check: { try SealedData.open($1, with: key) == $0 }
    }

    /// The way back, for a note that is not locked any more.
    /// - Parameter shownNames: what the note calls its files (`AttachmentPath.shownNames`), to name them by.
    public static func unseal(_ names: Set<String>, with keys: [NoteKeyMaterial], in root: URL, subdirectory: String = "", shownNames: [String: String] = [:]) throws -> [String: String] {
        try convert(names.filter(AttachmentPath.isLocked), in: root) { name, data in
            let new = AttachmentPath.newFileName(shownNames[name].map(stem) ?? LocalDate(.now).description,
                                                 extension: (AttachmentPath.openedName(name) as NSString).pathExtension)
            return (path(new, in: subdirectory, of: root), try open(data, with: keys))
        } check: { try open($0, with: keys) == $1 }
    }

    /// All or nothing: a failure takes back the files written so far.
    ///
    /// - Parameter check: compares the bytes read before with those that arrived in the new file.
    private static func convert(_ names: Set<String>, in root: URL, _ body: (String, Data) throws -> (String, Data), check: (Data, Data) throws -> Bool) throws -> [String: String] {
        var out: [String: String] = [:]
        do {
            for name in names.sorted() {
                try autoreleasepool {
                    let file = locate(name, in: root)
                    guard exists(file) else { return }
                    let data: Data
                    do { data = try read(file) } catch { throw Error.notDownloaded }
                    let (new, converted) = try body(name, data)
                    try write(new, in: root) { try converted.write(to: $0, options: .withoutOverwriting) }
                    out[name] = new
                    // The original is about to go: only once the copy is known to be good.
                    guard try check(data, try read(directory(in: root).appending(path: new, directoryHint: .notDirectory))) else { throw Error.notVerified }
                }
            }
        } catch {
            remove(Set(out.values), in: root)
            throw error
        }
        return out
    }

    /// Here, or in iCloud and not downloaded.
    private static func exists(_ file: URL) -> Bool {
        let placeholder = file.deletingLastPathComponent().appending(path: "." + file.lastPathComponent + ".icloud")
        return [file, placeholder].contains { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// Deletes attachment files, and the directory of a note that has none left. The caller has made sure that
    /// nothing links to them.
    public static func remove(_ names: Set<String>, in root: URL) {
        for name in names where AttachmentPath.isInside(name) {
            let file = locate(name, in: root)
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: .forDeleting, error: nil) { u in
                try? FileManager.default.removeItem(at: u)
            }
            // Only the note's own: a file on its way from another device would be the first in the notebook's.
            let parent = file.deletingLastPathComponent()
            guard parent.standardizedFileURL.path() != directory(in: root).standardizedFileURL.path() else { continue }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? ["?"]
            if left.allSatisfy({ $0 == ".DS_Store" }) { try? FileManager.default.removeItem(at: parent) }
        }
    }

    /// The bytes of an attachment, decrypted if it belongs to a locked note.
    public static func open(_ data: Data, with keys: [NoteKeyMaterial]) throws -> Data {
        guard let id = SealedData.keyID(of: data) else { return data }
        guard let key = keys.first(where: { $0.id == id }) else { throw NoteLockError.locked }
        return try SealedData.open(data, with: key)
    }

    /// Where files of locked notes are put, readable, while they are looked at. Emptied when the notes are locked again.
    public static var openedDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "OpenedAttachments", directoryHint: .isDirectory)
    }

    /// A readable copy of an encrypted attachment, to show in Quick Look. Call off the main thread.
    public static func openedCopy(of file: URL, with keys: [NoteKeyMaterial]) throws -> URL {
        let data = try open(try read(file), with: keys)
        let dir = openedDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let copy = dir.appending(path: AttachmentPath.openedName(file.lastPathComponent), directoryHint: .notDirectory)
        #if os(iOS)
        try data.write(to: copy, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: copy, options: .atomic)
        #endif
        return copy
    }

    public static func removeOpenedCopies() {
        try? FileManager.default.removeItem(at: openedDirectory)
    }

    /// Attachment files no live note links to (for tidying up later; nothing calls it yet). Those of a note that is
    /// removed for good are deleted by the sync pass that removes it.
    public static func unreferenced(in root: URL, bodies: [String]) -> [String] {
        let referenced = bodies.reduce(into: Set<String>()) { $0.formUnion(AttachmentPath.referenced(inMarkdown: $1)) }
        return all(in: root).filter { !referenced.contains($0) }
    }
}
