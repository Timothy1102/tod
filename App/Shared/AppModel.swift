import Foundation
import TodCore
import TodData
import TodEditor
import TodServices
import TodShared
import TodSync
import Observation
#if os(macOS)
import AppKit
#endif

/// Build-specific settings. Debug builds use their own index and their own folder so
/// experiments never touch real notes (PLAN.md 7.5).
enum AppConfig {
    #if DEBUG
    static let indexName = "Index-Debug"
    static let bookmarkKey = "syncFolderBookmark.debug"
    static let backupBookmarkKey = "backupFolderBookmark.debug"
    /// Debug builds refuse folders whose name does not end with this.
    static let requiredFolderSuffix: String? = "Dev"
    /// The list mirrored todos go into in Apple Reminders.
    static let remindersListName = "Tod Dev"
    #else
    static let indexName = "Index"
    static let bookmarkKey = "syncFolderBookmark"
    static let backupBookmarkKey = "backupFolderBookmark"
    static let requiredFolderSuffix: String? = nil
    static let remindersListName = "Tod"
    #endif

    /// The folder of the index, or nil for the system's usual place.
    ///
    /// On the Mac that would be loose in `~/Library/Application Support`, among every other app's files, so it has a
    /// folder of its own; an index still lying there is moved. The iPhone app has a container to itself.
    @MainActor static func databaseFolder() -> URL? {
        #if os(macOS)
        let folder = supportDirectory.appending(path: "Database", directoryHint: .isDirectory)
        do {
            try IndexStore.moveDatabase(name: indexName, from: .applicationSupportDirectory, to: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            // It stays where it is, and is moved another time.
            return nil
        }
        #else
        return nil
        #endif
    }

    /// Where per-device integration state lives (Spotlight and Reminders bookkeeping). Not synced.
    static var supportDirectory: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Tod", directoryHint: .isDirectory)
    }
    /// Background refresh task (iOS), listed in Info.plist.
    static var refreshTaskID: String { (Bundle.main.bundleIdentifier ?? "tod") + ".refresh" }

    /// Idle time after the last edit before files are written.
    static let writeDebounce: Duration = .milliseconds(1500)
    /// Rescan interval while the app is in front.
    static let periodicSync: Duration = .seconds(30)
    /// On the Mac, while another app is in front. The folder watcher reports changes at once; this is for those it misses.
    static let periodicSyncBehind: Duration = .seconds(300)
    /// Coming to the front doesn't start another pass this soon after the last one.
    static let recentSync: Duration = .seconds(5)
    /// A pass that takes longer than this is shown. (One that finds nothing among 7,000 files takes a second.)
    static let quietSync: Duration = .seconds(2)
    /// Reminders and Spotlight are updated after the first pass, but no later than this after the start.
    static let launchDelay: Duration = .seconds(5)
    /// Wait after the last change before the room everything takes is added up again: that looks at every file.
    static let storageDelay: Duration = .seconds(60)
    /// How much of SwiftData's log of changes is kept.
    static let changeLogAge: TimeInterval = 7 * 24 * 3600
    /// When reminders on date-only todos fire.
    static let defaultReminderTime = LocalTime(hour: 9, minute: 0)
    /// How long a just-completed todo stays in its list before it leaves.
    static let completionLinger: Duration = .milliseconds(1400)
    /// How long "Completed … Undo" stays up.
    static let toastDuration: Duration = .seconds(5)
    /// Wait after a sync pass that changed files before updating the backup copy (coalesces bursts).
    static let backupDelay: Duration = .seconds(10)
    /// Even without changes seen, the backup copy is compared with the folder this often.
    static let backupInterval: TimeInterval = 3600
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
    /// A record to open, requested from outside a window (a tapped notification, a link, Spotlight).
    var pendingOpen: DetailItem?
    /// A list, search or quick add to show, requested from outside a window (a link, a widget, a shortcut).
    var pendingLink: DeepLink?
    /// How reminders alert on this device: Tod's notifications or Apple Reminders.
    var reminderDelivery: ReminderDelivery = ReminderDelivery.saved {
        didSet { reminderDeliveryChanged(from: oldValue) }
    }
    /// Why the last Apple Reminders pass failed, if it did.
    var mirrorProblem: String?
    /// Todos completed a moment ago: they stay in their list briefly, checked, before leaving.
    private(set) var lingering: Set<String> = []
    /// What the lingering todos were before: a card stays in its column until it leaves.
    private(set) var statusBefore: [String: TodoStatus] = [:]
    /// Notes that were left empty and are gone.
    @ObservationIgnored private(set) var discardedNotes: Set<String> = []
    /// "Completed … Undo", "Deleted … Undo", "Added to Upcoming".
    var toast: Toast?
    /// Notifications are turned off for the app in System Settings.
    private(set) var notificationsDenied = false
    /// There are reminders, but this device was never asked whether they may alert (they came from another device).
    private(set) var remindersNeedPermission = false
    /// Records ("note/<id>", …) merged after a conflict, whose other version the user has not looked at.
    private(set) var unseenConflicts: Set<String> = []
    /// Trashed records to remove for good in the next sync pass ("Delete Now", "Empty").
    private(set) var pendingPurge: Set<RecordPath> = []
    /// Files of notes, todos and comments that are gone for good, which wait until it is certain that nothing else uses
    /// them. For the files of notes, that can take until the password for locked notes is entered. Kept, as that can
    /// be longer than the app runs.
    private var uncheckedAttachments: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "uncheckedAttachments") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "uncheckedAttachments") }
    }
    /// Pictures added to todos or taken out of them. They may be in a comment that is never sent, or come back with Undo,
    /// so whether something uses them is checked when the app starts the next time.
    private static let looseAttachmentsKey = "looseAttachments"

    /// - Parameter sources: links as they are in the text.
    func checkLater(_ sources: [String]) {
        guard !sources.isEmpty else { return }
        let known = UserDefaults.standard.stringArray(forKey: Self.looseAttachmentsKey) ?? []
        UserDefaults.standard.set(Set(known + sources.compactMap(AttachmentPath.fileName)).sorted(), forKey: Self.looseAttachmentsKey)
    }

    /// The same for pictures that can't come back: checked by the next sync pass.
    func checkSoon(_ sources: [String]) {
        guard !sources.isEmpty else { return }
        uncheckedAttachments.formUnion(sources.compactMap(AttachmentPath.fileName))
    }

    private func checkLooseAttachments() {
        uncheckedAttachments.formUnion(UserDefaults.standard.stringArray(forKey: Self.looseAttachmentsKey) ?? [])
        UserDefaults.standard.removeObject(forKey: Self.looseAttachmentsKey)
    }
    /// A sync pass stopped because this many records vanished from the folder at once; waits for the user.
    var massDeletion: Int?
    /// The user chose to keep records that vanished from the folder: automatic passes stop until
    /// they sync by hand.
    private(set) var syncPaused = false
    /// The backup copy in Google Drive or another folder (Mac).
    var backup = BackupState()
    /// Something finished that the user should hear about (an export, an import).
    var notice: Notice?
    /// A file operation in progress ("Exporting…").
    var busyMessage: String?
    /// The iPhone file picker is open to export or import.
    var filePicker: FilePickerPurpose?
    /// What the picker was last opened for; unlike `filePicker`, still set when its result arrives.
    var filePickerPurpose = FilePickerPurpose.importSource

    let notifications = ReminderNotifications()
    /// Accent colour, note font and size, light or dark.
    let appearance = Appearance()
    /// List, board or calendar, per list.
    let views = TodoViewStore()

    func report(_ error: any Error) {
        errorMessage = error.localizedDescription
    }

    @ObservationIgnored private let bookmark = FolderBookmark(defaultsKey: AppConfig.bookmarkKey)
    @ObservationIgnored private var access: FolderBookmark.Access?
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var periodic: Task<Void, Never>?
    /// A pass is under way. `status` says so only if it takes a while, or was asked for.
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var lastSyncStart: ContinuousClock.Instant?
    @ObservationIgnored private var syncRequestedWhileRunning = false
    @ObservationIgnored private var changeLogTrimmed: Date?
    @ObservationIgnored private var reminderUpdate: Task<Void, Never>?
    @ObservationIgnored let backupBookmark = FolderBookmark(defaultsKey: AppConfig.backupBookmarkKey)
    @ObservationIgnored var backupAccess: FolderBookmark.Access?
    @ObservationIgnored var backupTask: Task<Void, Never>?
    @ObservationIgnored lazy var spotlight = SpotlightIndexer(
        name: AppConfig.indexName, stateURL: AppConfig.supportDirectory.appending(path: "Spotlight-\(AppConfig.indexName).json"))
    /// The day Spotlight was last brought up to date, as some of its texts say "Tomorrow". Nil once something changed.
    @ObservationIgnored var spotlightDay: LocalDate?
    @ObservationIgnored lazy var remindersMirror = makeRemindersMirror()
    @ObservationIgnored var drainingInbox = false
    /// Folder and tag counts for the sidebar and the tag fields.
    var stats = AppModel.savedStats()
    /// Comments being written, by todo, so closing the todo doesn't lose them.
    @ObservationIgnored var commentDrafts: [String: PicturedText] = [:]
    @ObservationIgnored var statsTask: Task<Void, Never>?
    /// Keeps the keys of locked notes, for a forgotten password (Locking/AppModel+Locking.swift).
    @ObservationIgnored let noteKeychain = NoteKeychain(service: (Bundle.main.bundleIdentifier ?? AppConfig.indexName) + ".locked-notes")
    /// The note editors on screen, to save what is being typed before notes are locked.
    @ObservationIgnored let openEditors = NSHashTable<EditorController>.weakObjects()
    @ObservationIgnored var notesLastUsed = Date.now
    @ObservationIgnored var lockTimer: Task<Void, Never>?
    /// The room everything takes; nil until it was first measured.
    var storage: StorageUsage?
    @ObservationIgnored var storageTask: Task<Void, Never>?

    init() {
        do {
            store = IndexStore(container: try IndexStore.makeContainer(name: AppConfig.indexName, folder: AppConfig.databaseFolder()))
        } catch {
            // The index is a cache; if it cannot be opened, start from an empty one in memory
            // (the folder still holds everything) rather than crash.
            store = IndexStore(container: try! IndexStore.makeContainer(name: AppConfig.indexName, inMemory: true))
            status = .failed("Could not open the local index: \(error.localizedDescription)")
        }
        // Derived fields (plain text for search, previews) made by an older version are recomputed once.
        _ = try? store.reprojectIfNeeded(key: "projectionVersion.\(AppConfig.indexName)")
        store.onLocalChange = { [weak self] in
            guard let self else { return }
            countPendingChanges()
            spotlightDay = nil
            scheduleSync(after: AppConfig.writeDebounce)
            scheduleReminderUpdate()
            refreshStats()
        }
        notifications.onAction = { [weak self] action, todoID, rule in
            await self?.handleNotification(action, todoID: todoID, rule: rule)
        }
        refreshAppearance()
        checkLooseAttachments()
        openSavedFolder()
        openBackupFolder()
        startIntegrations()
        watchForDeviceLock()
        // The first pass does it sooner, if there is one and it succeeds.
        scheduleReminderUpdate(after: engine == nil ? .zero : AppConfig.launchDelay)
        refreshConflicts()
        refreshStats(after: .seconds(1))
    }

    var hasFolder: Bool {
        // `engine` is not observed; `folderName` changes with it and is, so views follow.
        _ = folderName
        return engine != nil
    }
    var folderURL: URL? { access?.url }

    // MARK: Folder

    enum FolderChoiceError: LocalizedError {
        case wrongFolderForDebug(picked: String, suffix: String)

        var errorDescription: String? {
            switch self {
            case .wrongFolderForDebug(let picked, let suffix):
                "“\(picked)” can’t be used: debug builds only use a folder whose name ends in “\(suffix)” (for example “Tod \(suffix)”), so they can never touch your real notes."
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
            // A different folder: the index belongs to the old folder.
            try store.eraseIndex()
            indexWasErased()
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
            watcher?.stop()
            let watcher = FolderWatcher(url: access.url) { [weak self] in
                Task { @MainActor in self?.scheduleSync(after: .milliseconds(500)) }
            }
            engine = SyncEngine(folder: LocalFolder(root: access.url, watcher: watcher), store: store)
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
            await self?.syncNow(automatic: true)
        }
    }

    /// - Parameter allowMassDeletion: the user confirmed that records missing from the folder were really deleted.
    /// - Parameter automatic: started by a timer, the folder watcher or the app moving to the background,
    ///   rather than by the user.
    func syncNow(allowMassDeletion: Bool = false, automatic: Bool = false) async {
        guard let engine else { return }
        if automatic && syncPaused { return }
        if !automatic { syncPaused = false }
        if isSyncing {
            syncRequestedWhileRunning = true
            if !automatic { status = .syncing }
            return
        }
        // Waiting for the user to decide about records that vanished; don't ask again every 30 s.
        if massDeletion != nil && !allowMassDeletion { return }
        isSyncing = true
        lastSyncStart = .now
        // Most passes find nothing and are over in a moment. Showing them would redraw every window, also the hidden ones.
        if !automatic { status = .syncing }
        let showing = Task { [weak self] in
            try? await Task.sleep(for: AppConfig.quietSync)
            if !Task.isCancelled { self?.status = .syncing }
        }
        let firstPass = lastReport == nil
        var finished: SyncReport?
        // A picture just pasted from a note that is about to go is still in use.
        if !pendingPurge.isEmpty { for editor in openEditors.allObjects { editor.flush() } }
        do {
            let checking = uncheckedAttachments
            defer {
                isSyncing = false
                showing.cancel()
            }
            let report = try await engine.sync(allowMassDeletion: allowMassDeletion, purging: pendingPurge, checking: checking)
            finished = report
            // Others may have been added during the pass.
            let unchecked = uncheckedAttachments.subtracting(checking).union(report.uncheckedAttachments)
            if unchecked != uncheckedAttachments { uncheckedAttachments = unchecked }
            if report != lastReport { lastReport = report }
            if massDeletion != nil { massDeletion = nil }
            for path in report.purged {
                try? store.deleteHistory(of: path)
            }
            // Anything no longer in the trash (restored, or removed elsewhere) is not to be purged.
            if !pendingPurge.isEmpty { pendingPurge = pendingPurge.subtracting(report.purged).filter { (try? store.isTrashed($0)) == true } }
            status = report.failures.isEmpty
                ? .idle(lastSync: .now)
                : .failed(String(localized: "\(report.failures.count) files could not be synced. They are retried on every pass."))
        } catch SyncError.massDeletion(let count) {
            massDeletion = count
            status = .failed(String(localized: "\(count) items disappeared from the folder. Waiting for you to confirm."))
        } catch {
            status = .failed(Self.describe(error))
        }
        countPendingChanges()
        refreshConflicts()
        let changedIndex = finished?.changedLocalIndex == true
        if changedIndex { spotlightDay = nil }
        // Another device may have chosen a different accent colour or font.
        if changedIndex || firstPass {
            refreshAppearance()
            refreshStats()
        }
        // Remote changes may have added, moved or completed reminders. The first pass also runs it:
        // the Apple Reminders mirror waits for the folder to be read, and a launch that changes
        // nothing would otherwise leave completions made in Reminders unapplied until the next edit.
        if changedIndex || (firstPass && finished != nil) {
            scheduleReminderUpdate()
        }
        let changedFolder = finished.map { !$0.written.isEmpty || !$0.removedAttachments.isEmpty } == true
        if firstPass || changedIndex || changedFolder {
            refreshStorage(after: firstPass ? .seconds(1) : AppConfig.storageDelay)
        }
        if changedIndex || changedFolder || (lastReport != nil && backupIsDue) {
            scheduleBackup()
        }
        trimChangeLog()
        // Tried again soon, also while another app is in front.
        if case .failed = status, !Self.isInFront { restartTimer() }
        if syncRequestedWhileRunning {
            syncRequestedWhileRunning = false
            scheduleSync(after: .milliseconds(200))
        }
    }

    /// Writes edits now, not after the usual pause. Does nothing if there are none.
    func writePendingChanges() async {
        guard store.dirtyCount > 0 || !pendingPurge.isEmpty else { return }
        debounce?.cancel()
        await syncNow(automatic: true)
    }

    private func countPendingChanges() {
        let count = store.dirtyCount
        if count != pendingChanges { pendingChanges = count }
    }

    /// Once a day: the app can run for weeks.
    private func trimChangeLog() {
        guard changeLogTrimmed.map({ Date.now.timeIntervalSince($0) > 24 * 3600 }) ?? true else { return }
        changeLogTrimmed = .now
        let container = store.container
        Task.detached(priority: .utility) {
            try? IndexStore.trimChangeLog(of: container, before: .now.addingTimeInterval(-AppConfig.changeLogAge))
        }
    }

    /// A sentence for the sync status instead of a Swift error dump.
    static func describe(_ error: any Error) -> String {
        switch error {
        case SyncError.unsupportedFormat(let format):
            return String(localized: "The folder was written by a newer version of Tod (format \(format)). Update this app to keep syncing.")
        case SyncError.manifestMissing:
            return String(localized: "The folder has no tod.json, so it may be the wrong folder or not available right now. Nothing was changed. Check the folder or choose it again.")
        case SyncError.massDeletion(let count):
            return String(localized: "\(count) items disappeared from the folder at once.")
        case let error as CocoaError where error.code == .fileReadNoPermission || error.code == .fileWriteNoPermission:
            return String(localized: "Tod lost access to the folder. Choose it again.")
        default:
            return error.localizedDescription
        }
    }

    /// App came to the foreground: rescan now and keep rescanning while active.
    func becameActive() {
        lockUnusedNotes()
        #if os(iOS)
        // New windows start with the system's light or dark.
        appearance.applyScheme()
        #endif
        watcher?.start()
        applySharedInbox()
        // At launch the first pass comes before it.
        scheduleReminderUpdate(after: lastReport == nil && hasFolder ? AppConfig.launchDelay : .zero)
        keepSyncing()
    }

    /// Rescans now and then again and again. The app or its popup came to the front.
    func keepSyncing() {
        // The app becomes active more than once as it starts.
        if lastSyncStart.map({ .now - $0 > AppConfig.recentSync }) ?? true { scheduleSync(after: .zero) }
        restartTimer()
    }

    private func restartTimer() {
        periodic?.cancel()
        periodic = Task { [weak self] in
            while let interval = self?.rescanInterval {
                try? await Task.sleep(for: interval, tolerance: interval / 10)
                if Task.isCancelled { return }
                await self?.syncNow(automatic: true)
            }
        }
    }

    private var rescanInterval: Duration {
        if case .failed = status { return AppConfig.periodicSync }
        return Self.isInFront ? AppConfig.periodicSync : AppConfig.periodicSyncBehind
    }

    private static var isInFront: Bool {
        #if os(macOS)
        // The popup takes the keyboard without making the app active.
        NSApp.isActive || MacIntegration.shared.menuBar?.isVisible == true
        #else
        true
        #endif
    }

    /// App is going to the background: write pending edits immediately.
    func willResignActive() {
        lockUnusedNotes()
        #if os(iOS)
        // On the Mac the app keeps running (menu bar), so it keeps syncing.
        periodic?.cancel()
        waitForDeviceLock()
        Task { await Self.scheduleBackgroundRefresh() }
        // Widgets and Spotlight see the latest state as soon as the app leaves the screen. (A Mac app has time for it.)
        reminderUpdate?.cancel()
        Task { await updateReminders(); await updateIntegrations() }
        #endif
        Task { await writePendingChanges() }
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
            // Widgets, Spotlight and Apple Reminders follow the same changes.
            await self?.updateIntegrations()
        }
    }

    /// Schedules the 64 soonest reminders of open todos (the iOS limit), and only those.
    func updateReminders() async {
        guard var todos = try? store.todosWithReminders() else { return }
        // Alerts come from Apple Reminders instead: no notifications of Tod's own (no duplicates).
        if reminderDelivery != .notifications { todos = [] }
        let plan = ReminderPlanner.plan(todos, defaultTime: AppConfig.defaultReminderTime)
        let byID = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let items = plan.compactMap { p in byID[p.todoID].map { (p, notificationContent(for: $0)) } }
        await notifications.update(items, liveTodoIDs: Set(byID.keys))
        notificationsDenied = await notifications.isDenied
        let undecided = await notifications.isUndecided
        remindersNeedPermission = undecided && !plan.isEmpty
    }

    /// A reminder was set on this device: the moment to ask whether it may alert, if that was never asked.
    func allowReminders() {
        guard reminderDelivery == .notifications else { return }
        Task {
            _ = await notifications.isAllowed(ask: true)
            await updateReminders()
        }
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
        if parts.isEmpty, let line = todo.notes.text.split(separator: "\n").first {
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
        await syncNow(automatic: true)
    }
}

// MARK: - Completing todos

extension AppModel {
    /// Completes or reopens a todo. A completed todo lingers in its list for a moment and can be undone
    /// from the message or with ⌘Z.
    func toggleDone(_ id: String, undoManager: UndoManager? = nil) {
        toggleDone([id], undoManager: undoManager)
    }

    /// Several at once: completes the open ones, or reopens them all when none is open.
    func toggleDone(_ ids: [String], undoManager: UndoManager? = nil) {
        let open = ids.filter { (try? store.record(Todo.self, id: $0))?.status.isOpen == true }
        if open.isEmpty { ids.forEach { reopen($0) } } else { complete(open, undoManager: undoManager) }
    }

    /// - Parameter lingers: false when it was dropped on a Done column, where it shows at once.
    /// - Parameter alsoUndo: what else its Undo puts back.
    func complete(_ ids: [String], lingers: Bool = true, undoManager: UndoManager? = nil,
                  alsoUndo: @escaping @MainActor (AppModel) -> Void = { _ in }) {
        let todos = ids.compactMap { try? store.record(Todo.self, id: $0) }
        guard let first = todos.first else { return }
        let before = Dictionary(todos.map { ($0.id, $0.status.isOpen ? $0.status : .todo) }, uniquingKeysWith: { a, _ in a })
        for (id, status) in before {
            if lingers {
                // Before the change, so a card has no moment in which it belongs to another column.
                statusBefore[id] = status
                lingering.insert(id)
            }
            update(Todo.self, id: id) { $0.setStatus(.done) }
        }
        let undo: @MainActor (AppModel) -> Void = { model in
            for (id, status) in before { model.reopen(id, to: status) }
            alsoUndo(model)
        }
        var message = Toast(symbol: "checkmark.circle.fill",
                            text: todos.count == 1 ? String(localized: "Completed “\(first.title.orUntitled())”") : String(localized: "Completed \(todos.count) todos"),
                            todos: Set(before.keys)) { [weak self] _ in if let self { undo(self) } }
        if todos.count == 1 {
            message.next = (try? store.nextOccurrence(after: first.id)).flatMap { $0.start ?? $0.deadline }?.displayText
        }
        show(message)
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { undo(model) }
        }
        undoManager?.setActionName(todos.count == 1 ? String(localized: "Complete Todo") : String(localized: "Complete Todos"))
        Task { [weak self] in
            try? await Task.sleep(for: AppConfig.completionLinger)
            for id in before.keys {
                self?.lingering.remove(id)
                self?.statusBefore[id] = nil
            }
        }
    }

    func reopen(_ id: String, to status: TodoStatus = .todo) {
        update(Todo.self, id: id) { $0.setStatus(status) }
        stopLingering(id)
    }

    /// The todo is where it belongs now; its "Completed" message no longer applies.
    func stopLingering(_ id: String) {
        lingering.remove(id)
        statusBefore[id] = nil
        if toast?.todos.contains(id) == true { toast = nil }
    }
}

// MARK: - Deleting notes and todos

extension AppModel {
    func trashNote(_ id: String, undoManager: UndoManager? = nil) { trash([.note(id)], undoManager: undoManager) }
    func trashTodo(_ id: String, undoManager: UndoManager? = nil) { trash([.todo(id)], undoManager: undoManager) }

    /// Moves notes and todos to Recently Deleted. Undone from the message or with ⌘Z.
    func trash(_ items: [DetailItem], undoManager: UndoManager? = nil) {
        guard let first = items.first else { return }
        let title = switch first {
        case .note(let id): (try? store.record(Note.self, id: id))?.title ?? ""
        case .todo(let id): (try? store.record(Todo.self, id: id))?.title ?? ""
        }
        perform {
            for item in items {
                switch item {
                case .note(let id): try store.trash(Note.self, id: id)
                case .todo(let id): try store.trashTodo(id: id)
                }
            }
            show(Toast(symbol: "trash", text: items.count == 1 ? String(localized: "Deleted “\(title.orUntitled())”") : String(localized: "Deleted \(items.count) items")) { [weak self] shell in
                self?.restore(items)
                #if os(macOS)
                // Back as it was: beside its list. A todo of the main window would come back in a dialog.
                if items.count == 1, !shell.opensInDialog(first) { shell.detail = first }
                #endif
            })
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated {
                    model.restore(items)
                    model.toast = nil
                    // The way forward again.
                    undoManager?.registerUndo(withTarget: model) { model in
                        MainActor.assumeIsolated { model.trash(items, undoManager: undoManager) }
                    }
                }
            }
            undoManager?.setActionName(items.count == 1 ? String(localized: "Delete “\(title.orUntitled())”") : String(localized: "Delete \(items.count) Items"))
        }
    }

    private func restore(_ items: [DetailItem]) {
        perform {
            for item in items {
                switch item {
                case .note(let id): try store.restoreNote(id: id)
                case .todo(let id): try store.restoreTodo(id: id)
                }
            }
        }
    }
}

// MARK: - History, conflicts, trash, index

extension AppModel {
    func refreshConflicts() {
        let keys = (try? store.unseenConflictKeys()) ?? []
        if keys != unseenConflicts { unseenConflicts = keys }
    }

    /// The record was merged after a conflict and the user has not looked at the other version yet.
    func hasUnseenConflict(_ path: RecordPath) -> Bool {
        unseenConflicts.contains("\(path.kind.rawValue)/\(path.id)")
    }

    func markConflictsSeen(_ path: RecordPath) {
        perform { try store.markConflictsSeen(path) }
        refreshConflicts()
    }

    func restoreVersion(_ version: VersionInfo) {
        perform { try store.restoreVersion(version.id) }
        markConflictsSeen(version.path)
    }

    /// Brings records back from Recently Deleted, with what they need to be found again. Undone from the message or with ⌘Z.
    func restoreDeleted(_ paths: [RecordPath], undoManager: UndoManager? = nil) {
        perform {
            let back = try store.restore(paths)
            guard !back.isEmpty else { return }
            pendingPurge.subtract(back.keys)
            let text: String
            if paths.count == 1, let file = try store.record(paths[0])?.content {
                let title = (file["title"] ?? file["name"])?.scalarText ?? ""
                text = String(localized: "Restored “\(title.orUntitled())”")
            } else {
                text = String(localized: "Restored \(paths.count) items")
            }
            show(Toast(symbol: "arrow.uturn.backward", text: text) { [weak self] _ in
                self?.perform { try self?.store.trashAgain(back) }
            })
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated {
                    model.perform { try model.store.trashAgain(back) }
                    model.toast = nil
                    undoManager?.registerUndo(withTarget: model) { model in
                        MainActor.assumeIsolated { model.restoreDeleted(paths, undoManager: undoManager) }
                    }
                }
            }
            undoManager?.setActionName(paths.count == 1 ? String(localized: "Restore") : String(localized: "Restore \(paths.count) Items"))
        }
    }

    /// Removes trashed records for good, on every device, in the next sync pass (started now).
    func deleteForever(_ paths: [RecordPath]) {
        guard !paths.isEmpty else { return }
        pendingPurge.formUnion(paths)
        scheduleSync(after: .zero)
    }

    /// A new note you changed your mind about: without a title and text it goes when you leave it. One that had text
    /// once goes to Recently Deleted; one that never had any is removed at once.
    func discardIfEmpty(_ id: String, unlessOpenIn shell: ShellState) {
        Task {
            // What was typed last is saved as the note closes.
            try? await Task.sleep(for: .milliseconds(700))
            // Not left at all, only out of sight: another tab on iPhone.
            guard shell.detail != .note(id), !shell.paths.values.joined().contains(.item(.note(id))),
                  let note = try? store.record(Note.self, id: id), !note.isDeleted, note.template == nil, note.daily == nil,
                  note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let hadText = ((try? store.versions(of: RecordPath(.note, id))) ?? []).contains {
                let old = Note(file: $0.content, fallbackID: id)
                return !(old.title + old.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            discardedNotes.insert(id)
            perform { try store.trash(Note.self, id: id) }
            if !hadText { deleteForever([RecordPath(.note, id)]) }
        }
    }

    /// Removes everything in Recently Deleted for good.
    func emptyTrash() {
        deleteForever((try? store.trashedPaths()) ?? [])
    }

    /// The user confirmed that the records missing from the folder were deleted on purpose.
    func confirmMassDeletion() {
        // Cleared now, so the alert closing doesn't read as "keep them".
        massDeletion = nil
        Task { await syncNow(allowMassDeletion: true) }
    }

    /// The user does not trust the folder right now: keep the records here and stop syncing until
    /// they sync by hand (or choose another folder).
    func keepMissingRecords() {
        if let count = massDeletion {
            status = .failed(String(localized: "Syncing is paused: \(count) items are missing from the folder. Check the folder, then choose Sync Now."))
        }
        massDeletion = nil
        syncPaused = true
    }

    /// Deletes the local index and reads everything back from the folder (PLAN.md 7.6).
    /// Edits not yet written are written first; if that fails, nothing is deleted.
    func rebuildIndex() async {
        await syncNow()
        guard store.dirtyCount == 0 else {
            errorMessage = String(localized: "Some changes could not be written to the folder yet, so the index was not rebuilt. Try again once syncing works.")
            return
        }
        do {
            try store.eraseIndex()
        } catch {
            report(error)
            return
        }
        indexWasErased()
        await syncNow()
        scheduleReminderUpdate()
    }

    func setArchived(_ noteID: String, _ archived: Bool) {
        update(Note.self, id: noteID) { $0.archived = archived }
    }
}
