import Foundation

/// Keeps a copy of the sync folder in another folder, typically inside Google Drive
/// (`~/Library/CloudStorage/GoogleDrive-…/My Drive`), so a second, independent cloud holds
/// everything (PLAN.md 7.4). One way only: the copy is never read back.
///
/// Safety rules, because this deletes files in the destination:
/// - The copy lives in its own folder, marked with a hidden `.notebook-backup.json`. Files are only
///   ever removed inside a folder carrying that mark; an existing folder without it is refused
///   unless it is empty.
/// - The source must contain `notebook.json`, so an unavailable or wrong source folder never
///   empties the copy.
/// - iCloud files not downloaded on this Mac yet are asked for and left as they are in the copy.
/// - Removing more than `massDeletionLimit` files (and more than half the copy) at once is held
///   back unless the caller allows it.
///
/// Cheap to run often: only files whose size or modification date differ are copied.
/// Call off the main thread; coordinated file access can block while iCloud or Drive is busy.
public struct FolderMirror: Sendable {
    public static let markerName = ".notebook-backup.json"
    static let manifestName = "notebook.json"

    public let source: URL
    public let destination: URL
    public var coordinated: Bool
    public var massDeletionLimit: Int

    /// - Parameter destination: the copy itself (created if missing), e.g. `My Drive/Tod`.
    public init(source: URL, destination: URL, coordinated: Bool = true, massDeletionLimit: Int = 50) {
        self.source = source
        self.destination = destination
        self.coordinated = coordinated
        self.massDeletionLimit = massDeletionLimit
    }

    /// Where the copy goes when the user picks `folder`: a subfolder named like the sync folder.
    public static func destination(in folder: URL, for source: URL) -> URL {
        folder.appending(path: source.lastPathComponent, directoryHint: .isDirectory)
    }

    public struct Report: Sendable, Equatable {
        public var copied = 0
        public var removed = 0
        public var unchanged = 0
        /// iCloud placeholders asked to download; copied on a later run.
        public var waitingForDownload = 0
        /// Deletions not done because there were too many at once.
        public var heldBackDeletions = 0
        /// Relative path → error.
        public var failures: [String: String] = [:]

        public init() {}
    }

    public enum Error: Swift.Error, LocalizedError, Equatable {
        case sourceNotNotebook
        case destinationNotEmpty(String)
        case overlapping

        public var errorDescription: String? {
            switch self {
            case .sourceNotNotebook:
                "The sync folder is not available right now (it has no notebook.json), so the backup was left as it is."
            case .destinationNotEmpty(let name):
                "“\(name)” already exists in the backup location and holds other files. Choose another location, or rename that folder."
            case .overlapping:
                "The backup can’t be inside the sync folder, or the other way round."
            }
        }
    }

    // MARK: Run

    public func run(allowMassDeletion: Bool = false) throws -> Report {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.appending(path: Self.manifestName).path(percentEncoded: false)) else {
            throw Error.sourceNotNotebook
        }
        let src = Self.standardPath(source), dst = Self.standardPath(destination)
        if src == dst || dst.hasPrefix(src + "/") || src.hasPrefix(dst + "/") { throw Error.overlapping }
        try prepareDestination()

        var report = Report()
        let sourceFiles = try listing(source, isSource: true, report: &report)
        let copyFiles = try listing(destination, isSource: false, report: &report)

        for (path, entry) in sourceFiles.sorted(by: { $0.key < $1.key }) {
            guard let stamp = entry else { continue } // not downloaded: keep whatever the copy has
            if let existing = copyFiles[path] ?? nil, existing.size == stamp.size,
               abs(existing.modified.timeIntervalSince(stamp.modified)) < 1 {
                report.unchanged += 1
                continue
            }
            do {
                try copy(path, modified: stamp.modified)
                report.copied += 1
            } catch {
                report.failures[path] = error.localizedDescription
            }
        }

        let stale = copyFiles.keys.filter { sourceFiles[$0] == nil }.sorted()
        if !allowMassDeletion, stale.count > massDeletionLimit, stale.count * 2 > copyFiles.count {
            report.heldBackDeletions = stale.count
        } else {
            for path in stale {
                do {
                    try remove(path)
                    report.removed += 1
                } catch {
                    report.failures[path] = error.localizedDescription
                }
            }
            removeEmptyDirectories(keeping: Set(sourceFiles.keys))
        }
        return report
    }

    /// Creates the copy's folder and mark, or checks that an existing folder is ours (or empty).
    func prepareDestination() throws {
        let fm = FileManager.default
        let marker = destination.appending(path: Self.markerName)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: destination.path(percentEncoded: false), isDirectory: &isDir) {
            if fm.fileExists(atPath: marker.path(percentEncoded: false)) { return }
            let contents = (try? fm.contentsOfDirectory(atPath: destination.path(percentEncoded: false))) ?? []
            guard isDir.boolValue, contents.allSatisfy({ $0.hasPrefix(".") }) else {
                throw Error.destinationNotEmpty(destination.lastPathComponent)
            }
        } else {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        }
        let info = ["source": source.path(percentEncoded: false), "created": Date.now.formatted(.iso8601)]
        let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        try write(data, to: marker)
    }

    // MARK: Listing

    struct Stamp: Equatable {
        var modified: Date
        var size: Int
    }

    /// Relative path → stamp, for every regular, non-hidden file. A source file that is only an
    /// iCloud placeholder maps to nil (and is asked to download).
    func listing(_ root: URL, isSource: Bool, report: inout Report) throws -> [String: Stamp?] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey,
                                      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return [:]
        }
        let base = Self.standardPath(root)
        var out: [String: Stamp?] = [:]
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let full = Self.standardPath(url)
            guard full.hasPrefix(base + "/") else { continue }
            let rel = String(full.dropFirst(base.count + 1))
            if isSource, v.isUbiquitousItem == true, let status = v.ubiquitousItemDownloadingStatus, status != .current {
                try? fm.startDownloadingUbiquitousItem(at: url)
                report.waitingForDownload += 1
                out[rel] = .some(nil)
                continue
            }
            out[rel] = Stamp(modified: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
        }
        return out
    }

    // MARK: File operations

    func copy(_ path: String, modified: Date) throws {
        let from = source.appending(path: path, directoryHint: .notDirectory)
        let to = destination.appending(path: path, directoryHint: .notDirectory)
        let data = try coordinatedRead(from) { try Data(contentsOf: $0) }
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(data, to: to)
        // Same date as the original, so the next run sees it as unchanged.
        try? coordinatedWrite(to, options: []) { u in
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: u.path(percentEncoded: false))
        }
    }

    func remove(_ path: String) throws {
        let u = destination.appending(path: path, directoryHint: .notDirectory)
        try coordinatedWrite(u, options: .forDeleting) { u in
            if FileManager.default.fileExists(atPath: u.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: u)
            }
        }
    }

    /// Directories in the copy that are empty and no longer in the source.
    func removeEmptyDirectories(keeping sourceFiles: Set<String>) {
        let fm = FileManager.default
        let sourceDirs = Set(sourceFiles.flatMap { path -> [String] in
            var parts = path.split(separator: "/").dropLast().map(String.init)
            var dirs: [String] = []
            while !parts.isEmpty {
                dirs.append(parts.joined(separator: "/"))
                parts.removeLast()
            }
            return dirs
        })
        guard let e = fm.enumerator(at: destination, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        let base = Self.standardPath(destination)
        var dirs: [String] = []
        for case let url as URL in e where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let full = Self.standardPath(url)
            guard full.hasPrefix(base + "/") else { continue }
            dirs.append(String(full.dropFirst(base.count + 1)))
        }
        // Deepest first, so a parent emptied by removing its children goes too.
        for dir in dirs.sorted(by: { $0.count > $1.count }) where !sourceDirs.contains(dir) {
            let u = destination.appending(path: dir, directoryHint: .isDirectory)
            let contents = (try? fm.contentsOfDirectory(atPath: u.path(percentEncoded: false))) ?? ["?"]
            if contents.allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(at: u) }
        }
    }

    func write(_ data: Data, to url: URL) throws {
        try coordinatedWrite(url, options: .forReplacing) { try data.write(to: $0, options: .atomic) }
    }

    static func standardPath(_ url: URL) -> String {
        var p = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    private func coordinatedRead<T>(_ u: URL, _ body: (URL) throws -> T) throws -> T {
        guard coordinated else { return try body(u) }
        var coordinationError: NSError?
        var result: Result<T, Swift.Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: u, options: [], error: &coordinationError) { u in
            result = Result { try body(u) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }

    private func coordinatedWrite<T>(_ u: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> T) throws -> T {
        guard coordinated else { return try body(u) }
        var coordinationError: NSError?
        var result: Result<T, Swift.Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: u, options: options, error: &coordinationError) { u in
            result = Result { try body(u) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }
}

#if os(macOS)
/// Finds the Google Drive for desktop folder on this Mac, to start the folder picker there.
public enum GoogleDriveLocation {
    /// `~/Library/CloudStorage/GoogleDrive-<account>` (the first account found), or nil. Only looks at the local
    /// folder that lists the accounts, not into the drive.
    public static func account(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let storage = home.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: storage.path(percentEncoded: false))) ?? []
        return names.sorted().first { $0.hasPrefix("GoogleDrive-") }.map { storage.appending(path: $0, directoryHint: .isDirectory) }
    }

    /// The account's `My Drive`, or the account's folder where that is called something else.
    ///
    /// Google Drive answers this, which can take many seconds: never call it on the main thread.
    public static func myDrive(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard let account = account(home: home) else { return nil }
        // The folder is called "My Drive" in English and localized in other languages.
        let children = (try? FileManager.default.contentsOfDirectory(atPath: account.path(percentEncoded: false))) ?? []
        return children.contains("My Drive") ? account.appending(path: "My Drive", directoryHint: .isDirectory) : account
    }
}
#endif
