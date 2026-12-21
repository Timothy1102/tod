import Foundation
import NotebookCore
import NotebookData
import NotebookSync
import Observation

/// Build-specific settings. Debug builds use their own index and their own folder so
/// experiments never touch real notes (PLAN.md 7.5).
enum AppConfig {
    #if DEBUG
    static let indexName = "Index-Debug"
    static let bookmarkKey = "syncFolderBookmark.debug"
    /// Debug builds refuse folders whose name does not end with this.
    static let requiredFolderSuffix: String? = "Dev"
    #else
    static let indexName = "Index"
    static let bookmarkKey = "syncFolderBookmark"
    static let requiredFolderSuffix: String? = nil
    #endif

    /// Idle time after the last edit before files are written.
    static let writeDebounce: Duration = .milliseconds(1500)
    /// Rescan interval while the app is in the foreground.
    static let periodicSync: Duration = .seconds(30)
}

enum SyncStatus: Equatable {
    case noFolder
    case idle(lastSync: Date?)
    case syncing
    case failed(String)
}

/// App-wide state: the index, the sync folder, and when to sync.
@MainActor
@Observable
final class AppModel {
    let store: IndexStore
    private(set) var status: SyncStatus = .noFolder
    private(set) var folderName: String?
    private(set) var lastReport: SyncReport?
    /// Local edits not yet written to the folder.
    private(set) var pendingChanges = 0
    /// Set to show the system folder picker (onboarding or "Change Folder…").
    var isPickingFolder = false
    var folderError: String?
    /// The last edit that failed, shown as an alert.
    var errorMessage: String?

    func report(_ error: any Error) {
        errorMessage = error.localizedDescription
    }

    @ObservationIgnored private let bookmark = FolderBookmark(defaultsKey: AppConfig.bookmarkKey)
    @ObservationIgnored private var access: FolderBookmark.Access?
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var periodic: Task<Void, Never>?
    @ObservationIgnored private var syncRequestedWhileRunning = false

    init() {
        do {
            store = IndexStore(container: try IndexStore.makeContainer(name: AppConfig.indexName))
        } catch {
            // The index is a cache; if it cannot be opened, start from an empty one in memory
            // (the folder still holds everything) rather than crash.
            store = IndexStore(container: try! IndexStore.makeContainer(name: AppConfig.indexName, inMemory: true))
            status = .failed("Could not open the local index: \(error.localizedDescription)")
        }
        store.onLocalChange = { [weak self] in
            guard let self else { return }
            pendingChanges = store.dirtyCount
            scheduleSync(after: AppConfig.writeDebounce)
        }
        openSavedFolder()
    }

    var hasFolder: Bool { engine != nil }
    var folderURL: URL? { access?.url }

    // MARK: Folder

    enum FolderChoiceError: LocalizedError {
        case wrongFolderForDebug(picked: String, suffix: String)

        var errorDescription: String? {
            switch self {
            case .wrongFolderForDebug(let picked, let suffix):
                "“\(picked)” can’t be used: debug builds only use a folder whose name ends in “\(suffix)” (for example “Notebook \(suffix)”), so they can never touch your real notes."
            }
        }
    }

    /// Result of the system folder picker.
    func handlePickedFolder(_ result: Result<URL, any Error>) {
        do {
            try choose(folder: try result.get())
            folderError = nil
        } catch {
            folderError = error.localizedDescription
        }
    }

    /// Called with the folder the user picked in the system folder picker.
    func choose(folder url: URL) throws {
        if let suffix = AppConfig.requiredFolderSuffix, !url.lastPathComponent.hasSuffix(suffix) {
            throw FolderChoiceError.wrongFolderForDebug(picked: url.lastPathComponent, suffix: suffix)
        }
        let switching = engine != nil
        try bookmark.save(url)
        if switching {
            // A different notebook: the index belongs to the old folder.
            try store.eraseIndex()
        }
        openSavedFolder()
    }

    private func openSavedFolder() {
        guard bookmark.hasFolder else {
            status = .noFolder
            return
        }
        do {
            let access = try bookmark.open()
            self.access = access
            folderName = access.url.lastPathComponent
            engine = SyncEngine(folder: LocalFolder(root: access.url), store: store)
            watcher?.stop()
            let watcher = FolderWatcher(url: access.url) { [weak self] in
                Task { @MainActor in self?.scheduleSync(after: .milliseconds(500)) }
            }
            watcher.start()
            self.watcher = watcher
            status = .idle(lastSync: nil)
            scheduleSync(after: .zero)
        } catch {
            engine = nil
            status = .failed("Could not open the sync folder. Pick it again. (\(error.localizedDescription))")
        }
    }

    // MARK: Sync triggers

    func scheduleSync(after delay: Duration) {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard let engine else { return }
        if status == .syncing {
            syncRequestedWhileRunning = true
            return
        }
        status = .syncing
        do {
            let report = try await engine.sync()
            lastReport = report
            status = report.failures.isEmpty
                ? .idle(lastSync: .now)
                : .failed("\(report.failures.count) file(s) could not be synced")
        } catch {
            status = .failed(String(describing: error))
        }
        pendingChanges = store.dirtyCount
        if syncRequestedWhileRunning {
            syncRequestedWhileRunning = false
            scheduleSync(after: .milliseconds(200))
        }
    }

    /// App came to the foreground: rescan now and keep rescanning while active.
    func becameActive() {
        watcher?.start()
        scheduleSync(after: .zero)
        periodic?.cancel()
        periodic = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: AppConfig.periodicSync)
                await self?.syncNow()
            }
        }
    }

    /// App is going to the background: write pending edits immediately.
    func willResignActive() {
        #if os(iOS)
        // On the Mac the app keeps running (menu bar), so it keeps syncing.
        periodic?.cancel()
        #endif
        debounce?.cancel()
        Task { await syncNow() }
    }
}
