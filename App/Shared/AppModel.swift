import Foundation
import NotebookCore
import NotebookData
import NotebookServices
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
    /// When reminders on date-only todos fire.
    static let defaultReminderTime = LocalTime(hour: 9, minute: 0)
    /// How long a just-completed todo stays in its list before it leaves.
    static let completionLinger: Duration = .milliseconds(1400)
    /// How long "Completed … Undo" stays up.
    static let toastDuration: Duration = .seconds(5)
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
    /// A record to open, requested from outside a window (a tapped notification).
    var pendingOpen: DetailItem?
    /// Todos completed a moment ago: they stay in their list briefly, checked, before leaving.
    private(set) var lingering: Set<String> = []
    /// "Completed … Undo", shown after completing a todo.
    var completionToast: CompletionToast?
    /// Notifications are turned off for the app in System Settings.
    private(set) var notificationsDenied = false

    let notifications = ReminderNotifications()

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
    @ObservationIgnored private var reminderUpdate: Task<Void, Never>?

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
            scheduleReminderUpdate()
        }
        notifications.onAction = { [weak self] action, todoID, rule in
            await self?.handleNotification(action, todoID: todoID, rule: rule)
        }
        openSavedFolder()
        scheduleReminderUpdate(after: .zero)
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
        // Remote changes may have added, moved or completed reminders.
        if lastReport?.changedLocalIndex == true {
            scheduleReminderUpdate()
        }
        if syncRequestedWhileRunning {
            syncRequestedWhileRunning = false
            scheduleSync(after: .milliseconds(200))
        }
    }

    /// App came to the foreground: rescan now and keep rescanning while active.
    func becameActive() {
        watcher?.start()
        scheduleReminderUpdate(after: .zero)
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

// MARK: - Reminders

extension AppModel {
    /// Recomputes the pending reminder notifications shortly (coalescing bursts of edits).
    func scheduleReminderUpdate(after delay: Duration = .milliseconds(800)) {
        reminderUpdate?.cancel()
        reminderUpdate = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.updateReminders()
        }
    }

    /// Schedules the 64 soonest reminders of open todos (the iOS limit), and only those.
    func updateReminders() async {
        guard let todos = try? store.todosWithReminders() else { return }
        let plan = ReminderPlanner.plan(todos, defaultTime: AppConfig.defaultReminderTime)
        let byID = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let items = plan.compactMap { p in byID[p.todoID].map { (p, notificationContent(for: $0)) } }
        await notifications.update(items, liveTodoIDs: Set(byID.keys))
        notificationsDenied = await notifications.isDenied
    }

    private func notificationContent(for todo: Todo) -> ReminderNotifications.Content {
        var parts: [String] = []
        if let deadline = todo.deadline {
            parts.append(String(localized: "Due \(deadline.displayText)"))
        } else if let start = todo.start {
            parts.append(start.displayText)
        }
        if let p = todo.project, let project = try? store.record(Project.self, id: p), !project.title.isEmpty {
            parts.append(project.title)
        }
        if parts.isEmpty, let line = todo.body.split(separator: "\n").first {
            parts.append(String(line.prefix(120)))
        }
        return .init(title: todo.title.orUntitled(), body: parts.joined(separator: " · "))
    }

    private func handleNotification(_ action: ReminderNotifications.Action, todoID: String, rule: Int) async {
        let t = AppConfig.defaultReminderTime
        switch action {
        case .open:
            pendingOpen = .todo(todoID)
            return
        case .complete:
            update(Todo.self, id: todoID) { $0.setStatus(.done) }
        case .snooze:
            update(Todo.self, id: todoID) { $0.snooze(until: .now.addingTimeInterval(3600), defaultTime: t) }
        case .tomorrow:
            update(Todo.self, id: todoID) { $0.postponeToTomorrow(firedRule: rule, defaultTime: t) }
        }
        // The app may be running in the background only for this: write the file and reschedule now.
        reminderUpdate?.cancel()
        await updateReminders()
        await syncNow()
    }
}

// MARK: - Completing todos

/// "Completed “…” — Undo" after completing a todo.
struct CompletionToast: Identifiable, Equatable {
    let id = UUID()
    let todoID: String
    let title: String
}

extension AppModel {
    /// Completes or reopens a todo. A completed todo lingers in its list for a moment and can be undone
    /// from the toast or with ⌘Z.
    func toggleDone(_ id: String, undoManager: UndoManager? = nil) {
        guard let todo = try? store.record(Todo.self, id: id) else { return }
        if todo.status.isOpen {
            complete(id, title: todo.title, undoManager: undoManager)
        } else {
            reopen(id)
        }
    }

    func complete(_ id: String, title: String, undoManager: UndoManager? = nil) {
        update(Todo.self, id: id) { $0.setStatus(.done) }
        lingering.insert(id)
        completionToast = CompletionToast(todoID: id, title: title.orUntitled())
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.reopen(id) }
        }
        undoManager?.setActionName(String(localized: "Complete Todo"))
        let toastID = completionToast?.id
        Task { [weak self] in
            try? await Task.sleep(for: AppConfig.completionLinger)
            self?.lingering.remove(id)
            try? await Task.sleep(for: AppConfig.toastDuration - AppConfig.completionLinger)
            if let self, completionToast?.id == toastID { completionToast = nil }
        }
    }

    func reopen(_ id: String) {
        update(Todo.self, id: id) { $0.setStatus(.todo) }
        lingering.remove(id)
        if completionToast?.todoID == id { completionToast = nil }
    }
}
