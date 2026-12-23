import Foundation
import NotebookCore

/// Writes a tidy export (`TidyExport.files`) into a new folder.
public enum ExportWriter {
    /// Creates `<parent>/<name>` (or `<name> 2`, … if taken), writes the files into it and copies the
    /// sync folder's attachments. Returns the new folder.
    @discardableResult
    public static func write(_ files: [ExportedFile], named name: String, in parent: URL, attachmentsFrom syncFolder: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let existing = Set(((try? fm.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? []).map { $0.lowercased() })
        var taken = existing
        let folderName = ExportFileName.unique(ExportFileName.safe(name, fallback: "Tod Export"), ext: nil, taken: &taken)
        let root = parent.appending(path: folderName, directoryHint: .isDirectory)

        try coordinatedWrite(root) { root in
            try fm.createDirectory(at: root, withIntermediateDirectories: false)
            for file in files {
                let u = root.appending(path: file.path, directoryHint: .notDirectory)
                try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: u, options: .atomic)
            }
            if let syncFolder {
                try copyAttachments(from: syncFolder.appending(path: "attachments", directoryHint: .isDirectory),
                                    to: root.appending(path: TidyExport.attachmentsDirectory, directoryHint: .isDirectory))
            }
        }
        return root
    }

    static func copyAttachments(from dir: URL, to target: URL) throws {
        let fm = FileManager.default
        // Those of locked notes stay behind, like the notes.
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [])
            .filter { !$0.hasPrefix(".") && !AttachmentPath.isLocked(fileName: $0) }
        guard !names.isEmpty else { return }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for name in names {
            let from = dir.appending(path: name, directoryHint: .notDirectory)
            var coordinationError: NSError?
            var copyError: (any Error)?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: from, options: [], error: &coordinationError) { u in
                do { try fm.copyItem(at: u, to: target.appending(path: name, directoryHint: .notDirectory)) } catch { copyError = error }
            }
            if let e = coordinationError ?? copyError { throw e }
        }
    }

    private static func coordinatedWrite(_ u: URL, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, any Error> = .success(())
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: u, options: [], error: &coordinationError) { u in
            result = Result { try body(u) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }
}

/// Reads Markdown files for `MarkdownImport`: a whole folder (recursively), or single files.
public enum MarkdownFileReader {
    public enum Error: Swift.Error, LocalizedError, Equatable {
        case isNotebookFolder
        case insideSyncFolder
        case tooManyFiles(Int)

        public var errorDescription: String? {
            switch self {
            case .isNotebookFolder:
                "This is a Tod sync folder. To use it, choose it as the sync folder instead of importing it."
            case .insideSyncFolder:
                "This folder is inside your sync folder. Tod already reads everything there."
            case .tooManyFiles(let n):
                "The folder holds more than \(n) files. Import a smaller folder."
            }
        }
    }

    public static let maxFiles = 20_000

    /// - Parameter syncFolder: refused as a source (and anything inside it), so nothing is imported twice.
    /// - Returns: the folder's name (nil for a single file) and its importable files.
    public static func read(_ url: URL, syncFolder: URL?) throws -> (rootName: String?, sources: [MarkdownImport.Source]) {
        let fm = FileManager.default
        if let syncFolder {
            let s = standardPath(syncFolder), u = standardPath(url)
            if u == s || u.hasPrefix(s + "/") { throw Error.insideSyncFolder }
        }
        var isDir: ObjCBool = false
        _ = fm.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDir)
        guard isDir.boolValue else {
            guard MarkdownImport.accepts(url.lastPathComponent) else { return (nil, []) }
            return (nil, [try source(url, path: url.lastPathComponent)])
        }

        let root = url.path(percentEncoded: false)
        if fm.fileExists(atPath: url.appending(path: "notebook.json").path(percentEncoded: false)),
           fm.fileExists(atPath: url.appending(path: "notes").path(percentEncoded: false)) {
            throw Error.isNotebookFolder
        }
        guard let e = fm.enumerator(atPath: root) else { return (url.lastPathComponent, []) }
        var sources: [MarkdownImport.Source] = []
        var count = 0
        while let rel = e.nextObject() as? String {
            let name = (rel as NSString).lastPathComponent
            if name.hasPrefix(".") {
                if (e.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory { e.skipDescendants() }
                continue
            }
            guard (e.fileAttributes?[.type] as? FileAttributeType) == .typeRegular else { continue }
            count += 1
            if count > maxFiles { throw Error.tooManyFiles(maxFiles) }
            guard MarkdownImport.accepts(rel) else { continue }
            sources.append(try source(url.appending(path: rel, directoryHint: .notDirectory), path: rel))
        }
        return (url.lastPathComponent, sources)
    }

    static func source(_ url: URL, path: String) throws -> MarkdownImport.Source {
        var coordinationError: NSError?
        var result: Result<MarkdownImport.Source, any Swift.Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in
            result = Result {
                let v = try? u.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                return MarkdownImport.Source(path: path, data: try Data(contentsOf: u),
                                             created: v?.creationDate, modified: v?.contentModificationDate)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }

    static func standardPath(_ url: URL) -> String {
        var p = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
