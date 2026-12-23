import Foundation
import TodCore

/// A sync folder on the file system (typically inside iCloud Drive).
///
/// All reads and writes go through `NSFileCoordinator` when `coordinated` is true, so the
/// app and the iCloud daemon never trip over each other. Call from a background context:
/// coordination can block while iCloud is working on a file.
public struct LocalFolder: FolderAccess {
    public let root: URL
    public let coordinated: Bool
    /// The app's own watcher of this folder, to tell it which changes are the app's.
    private let watcher: FolderWatcher?

    public init(root: URL, coordinated: Bool = true, watcher: FolderWatcher? = nil) {
        self.root = root
        self.coordinated = coordinated
        self.watcher = watcher
    }

    private var fm: FileManager { .default }

    func url(_ path: RecordPath) -> URL {
        root.appending(path: path.kind.directory, directoryHint: .isDirectory)
            .appending(path: path.fileName, directoryHint: .notDirectory)
    }

    func directory(_ kind: RecordKind) -> URL {
        root.appending(path: kind.directory, directoryHint: .isDirectory)
    }

    // MARK: FolderAccess

    public func ensureDirectories() throws {
        for kind in RecordKind.allCases {
            try fm.createDirectory(at: directory(kind), withIntermediateDirectories: true)
        }
    }

    public func readRootFile(_ name: String) throws -> Data? {
        let u = root.appending(path: name, directoryHint: .notDirectory)
        guard fm.fileExists(atPath: u.path(percentEncoded: false)) else { return nil }
        return try coordinatedRead(u) { try Data(contentsOf: $0) }
    }

    public func writeRootFile(_ name: String, data: Data) throws {
        let u = root.appending(path: name, directoryHint: .notDirectory)
        try coordinatedWrite(u, options: .forReplacing) { u in
            try data.write(to: u, options: .atomic)
            watcher?.ignore(u, as: try stamp(u))
        }
    }

    public func removeRootFile(_ name: String) throws {
        let u = root.appending(path: name, directoryHint: .notDirectory)
        try coordinatedWrite(u, options: .forDeleting) { u in
            if fm.fileExists(atPath: u.path(percentEncoded: false)) { try fm.removeItem(at: u) }
        }
    }

    public func list(_ kind: RecordKind) throws -> [FolderEntry] {
        let dir = directory(kind)
        guard fm.fileExists(atPath: dir.path(percentEncoded: false)) else { return [] }
        let keys: [URLResourceKey] = [
            .contentModificationDateKey, .fileSizeKey, .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey, .isRegularFileKey,
        ]
        let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [])
        let ext = "." + kind.fileExtension
        let names = Set(urls.map(\.lastPathComponent))

        var entries: [String: FolderEntry] = [:]
        var duplicateBases = Set<String>()

        for u in urls {
            let name = u.lastPathComponent
            // Legacy iCloud placeholder: ".<id>.md.icloud"
            if name.hasPrefix("."), name.hasSuffix(ext + ".icloud") {
                let id = String(name.dropFirst().dropLast(ext.count + ".icloud".count))
                guard !id.isEmpty, entries[id] == nil else { continue }
                entries[id] = FolderEntry(path: RecordPath(kind, id), stamp: nil, isDownloaded: false)
                continue
            }
            guard name.hasSuffix(ext), !name.hasPrefix(".") else { continue }
            let id = String(name.dropLast(ext.count))
            if let base = Self.duplicateBase(of: id), names.contains(base + ext) {
                duplicateBases.insert(base)
                continue
            }
            let values = try? u.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == false { continue }
            var downloaded = true
            if values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus {
                downloaded = status == .current
            }
            let stamp = values.flatMap { v -> FileStamp? in
                guard let m = v.contentModificationDate else { return nil }
                return FileStamp(modified: m, size: v.fileSize ?? 0)
            }
            entries[id] = FolderEntry(
                path: RecordPath(kind, id),
                stamp: downloaded ? stamp : nil,
                isDownloaded: downloaded,
                hasConflicts: values?.ubiquitousItemHasUnresolvedConflicts == true
            )
        }
        for base in duplicateBases {
            entries[base]?.hasConflicts = true
        }
        return entries.values.sorted { $0.path < $1.path }
    }

    public func read(_ path: RecordPath) throws -> (data: Data, stamp: FileStamp) {
        let u = url(path)
        return try coordinatedRead(u) { u in
            let data = try Data(contentsOf: u)
            return (data, try stamp(u))
        }
    }

    @discardableResult
    public func write(_ path: RecordPath, data: Data) throws -> FileStamp {
        let u = url(path)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try coordinatedWrite(u, options: .forReplacing) { u in
            try data.write(to: u, options: .atomic)
            let stamp = try stamp(u)
            watcher?.ignore(u, as: stamp)
            return stamp
        }
    }

    public func remove(_ path: RecordPath) throws {
        let u = url(path)
        try coordinatedWrite(u, options: .forDeleting) { u in
            if fm.fileExists(atPath: u.path(percentEncoded: false)) {
                try fm.removeItem(at: u)
                watcher?.ignore(u, as: nil)
            }
        }
    }

    public func removeAttachment(_ name: String) throws {
        // Names come from links in notes: never anything outside the directory.
        guard AttachmentPath.isInside(name) else { return }
        let u = root.appending(path: AttachmentPath.directory, directoryHint: .isDirectory).appending(path: name, directoryHint: .notDirectory)
        try coordinatedWrite(u, options: .forDeleting) { u in
            if fm.fileExists(atPath: u.path(percentEncoded: false)) {
                try fm.removeItem(at: u)
            }
        }
        guard name.contains("/") else { return }
        // The note's directory goes with its last file.
        let parent = u.deletingLastPathComponent()
        let left = (try? fm.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? ["?"]
        if left.allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(at: parent) }
    }

    public func requestDownload(_ path: RecordPath) {
        try? fm.startDownloadingUbiquitousItem(at: url(path))
    }

    public func conflictVersions(_ path: RecordPath) throws -> [Data] {
        let u = url(path)
        var out: [Data] = []
        for v in NSFileVersion.unresolvedConflictVersionsOfItem(at: u) ?? [] {
            if let d = try? coordinatedRead(v.url, { try Data(contentsOf: $0) }) { out.append(d) }
        }
        for dup in duplicateURLs(of: path) {
            if let d = try? coordinatedRead(dup, { try Data(contentsOf: $0) }) { out.append(d) }
        }
        return out
    }

    public func resolveConflicts(_ path: RecordPath) throws {
        let u = url(path)
        if let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: u), !versions.isEmpty {
            try coordinatedWrite(u, options: []) { u in
                for v in versions { v.isResolved = true }
                try NSFileVersion.removeOtherVersionsOfItem(at: u)
            }
        }
        for dup in duplicateURLs(of: path) {
            try coordinatedWrite(dup, options: .forDeleting) { try fm.removeItem(at: $0) }
        }
    }

    // MARK: Helpers

    /// "<id> 2" → "<id>" (iCloud/Finder name-collision copies).
    static func duplicateBase(of id: String) -> String? {
        guard let match = id.wholeMatch(of: /(.+) \d+/) else { return nil }
        return String(match.output.1)
    }

    private func duplicateURLs(of path: RecordPath) -> [URL] {
        let dir = directory(path.kind)
        let ext = "." + path.kind.fileExtension
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { u in
            let name = u.lastPathComponent
            guard name.hasSuffix(ext) else { return false }
            return Self.duplicateBase(of: String(name.dropLast(ext.count))) == path.id
        }
    }

    private func stamp(_ u: URL) throws -> FileStamp {
        let v = try u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return FileStamp(modified: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
    }

    private func coordinatedRead<T>(_ u: URL, _ body: (URL) throws -> T) throws -> T {
        guard coordinated else { return try body(u) }
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: u, options: [], error: &coordinationError) { u in
            result = Result { try body(u) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }

    private func coordinatedWrite<T>(_ u: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> T) throws -> T {
        guard coordinated else { return try body(u) }
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: u, options: options, error: &coordinationError) { u in
            result = Result { try body(u) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }
}
