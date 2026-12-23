import Foundation
import Synchronization

/// Tells the app when something inside the sync folder changed (an edit arriving from
/// iCloud, or a tool editing a file), so it can run a sync pass right away instead of
/// waiting for the next periodic one.
///
/// The system also reports what the app writes itself, whether or not the file coordinator knows the presenter. Each
/// write would start another pass that finds nothing, so a file that is still as the app left it is not reported.
public final class FolderWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    public let presentedItemURL: URL?
    public let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void
    private var isRegistered = false
    /// How the app left the files it wrote; nil for one it removed.
    private let own = Mutex<[String: FileStamp?]>([:])

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = url
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "tod.folder-watcher"
        presentedItemOperationQueue = queue
        self.onChange = onChange
        super.init()
    }

    public func start() {
        guard !isRegistered else { return }
        NSFileCoordinator.addFilePresenter(self)
        isRegistered = true
    }

    public func stop() {
        guard isRegistered else { return }
        NSFileCoordinator.removeFilePresenter(self)
        isRegistered = false
    }

    deinit { if isRegistered { NSFileCoordinator.removeFilePresenter(self) } }

    /// The app wrote or removed this file.
    func ignore(_ url: URL, as stamp: FileStamp?) {
        own.withLock { $0[Self.key(url)] = .some(stamp) }
    }

    /// Reported paths can be spelled differently (`/private/var`), so only the end of them counts.
    private static func key(_ url: URL) -> String {
        url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
    }

    private func isOwnChange(_ url: URL) -> Bool {
        // Written in one step, a file is first "<name>.sb-…". Whoever writes it, its real name is reported too.
        let name = url.lastPathComponent
        if let temporary = name.range(of: ".sb-") {
            let file = url.deletingLastPathComponent().appending(path: name[..<temporary.lowerBound], directoryHint: .notDirectory)
            return own.withLock { $0.keys.contains(Self.key(file)) }
        }
        guard let left = own.withLock({ $0[Self.key(url)] }) else { return false }
        // Asked anew each time: a URL remembers its answers.
        var url = url
        url.removeAllCachedResourceValues()
        let now = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .ubiquitousItemHasUnresolvedConflictsKey])
        // iCloud may keep the app's version and still have another one to merge.
        if now?.ubiquitousItemHasUnresolvedConflicts == true { return false }
        return now.flatMap { v in v.contentModificationDate.map { FileStamp(modified: $0, size: v.fileSize ?? 0) } } == left
    }

    public func presentedSubitemDidChange(at url: URL) { if !isOwnChange(url) { onChange() } }
    public func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { onChange() }
    public func presentedSubitemDidAppear(at url: URL) { if !isOwnChange(url) { onChange() } }
    public func accommodatePresentedSubitemDeletion(at url: URL) async throws { onChange() }
    public func presentedItemDidChange() { onChange() }
}
