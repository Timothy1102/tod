import Foundation

/// Tells the app when something inside the sync folder changed (an edit arriving from
/// iCloud, or a tool editing a file), so it can run a sync pass right away instead of
/// waiting for the next periodic one.
///
/// Callbacks are coalesced: a burst of file events produces one call.
public final class FolderWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    public let presentedItemURL: URL?
    public let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void
    private var isRegistered = false

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = url
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "notebook.folder-watcher"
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

    public func presentedSubitemDidChange(at url: URL) { onChange() }
    public func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { onChange() }
    public func presentedSubitemDidAppear(at url: URL) { onChange() }
    public func accommodatePresentedSubitemDeletion(at url: URL) async throws { onChange() }
    public func presentedItemDidChange() { onChange() }
}
