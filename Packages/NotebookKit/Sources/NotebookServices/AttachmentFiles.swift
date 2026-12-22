import Foundation
import NotebookCore

/// Attachment files in the sync folder (`attachments/<UUID>.<ext>`): written once, never changed,
/// so two devices never write the same file and nothing can conflict (PLAN.md 6.1).
public enum AttachmentFiles {
    public struct Stored: Sendable, Equatable {
        /// The name in `attachments/`.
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

        public var errorDescription: String? {
            switch self {
            case .tooLarge(let mb): String(localized: "The file is larger than \(mb) MB. Attachments are kept in your iCloud Drive, so very large files are better linked than attached.")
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
        AttachmentPath.fileName(fromSource: source).map { directory(in: root).appending(path: $0, directoryHint: .notDirectory) }
    }

    /// Writes bytes (a pasted or photographed image) as a new attachment. Call off the main thread.
    public static func store(data: Data, fileExtension: String, name: String?, in root: URL) throws -> Stored {
        guard data.count <= maximumBytes else { throw Error.tooLarge(maximumBytes / 1024 / 1024) }
        let fileName = AttachmentPath.newFileName(extension: fileExtension)
        try write(fileName, in: root) { try data.write(to: $0, options: .withoutOverwriting) }
        let shown = name ?? (fileExtension.isEmpty ? fileName : "\(String(localized: "Attachment")).\(fileExtension)")
        return Stored(fileName: fileName, displayName: shown, isImage: AttachmentPath.isImage(fileName: fileName))
    }

    /// Copies a file in as a new attachment, keeping its extension; its name is what the note shows.
    public static func store(copyOf source: URL, in root: URL) throws -> Stored {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maximumBytes else { throw Error.tooLarge(maximumBytes / 1024 / 1024) }
        let fileName = AttachmentPath.newFileName(extension: source.pathExtension)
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

    private static func write(_ fileName: String, in root: URL, _ body: (URL) throws -> Void) throws {
        let dir = directory(in: root)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appending(path: fileName, directoryHint: .notDirectory)
        var error: NSError?
        var thrown: Swift.Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: target, options: [], error: &error) { u in
            do { try body(u) } catch { thrown = error }
        }
        if let e = error ?? thrown { throw e }
    }

    /// Attachment files no live note links to (for tidying up later; nothing deletes them automatically).
    public static func unreferenced(in root: URL, bodies: [String]) -> [String] {
        let referenced = bodies.reduce(into: Set<String>()) { $0.formUnion(AttachmentPath.referenced(inMarkdown: $1)) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory(in: root).path(percentEncoded: false))) ?? []
        return names.filter { !$0.hasPrefix(".") && !referenced.contains($0) }.sorted()
    }
}
