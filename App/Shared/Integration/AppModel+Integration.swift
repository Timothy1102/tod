import CoreSpotlight
import Foundation
import TodCore
import TodData
import TodServices
import TodShared
import SwiftData
#if os(iOS)
import BackgroundTasks
import WidgetKit
#endif

// System integration (PLAN.md Phase 8): deep links, Spotlight, the widgets' snapshot, actions queued
// by extensions, Apple Reminders mirroring, background refresh.

/// How todo reminders alert on this device.
enum ReminderDelivery: String, CaseIterable, Identifiable {
    /// Tod schedules its own notifications (with Complete / Snooze / Tomorrow buttons).
    case notifications
    /// This device copies todos with reminders into a list in Apple Reminders, whose alerts reach every
    /// device; Tod's own notifications are off here.
    case mirror
    /// Another device does the mirroring; this one relies on Apple Reminders and stays quiet.
    case elsewhere

    var id: String { rawValue }

    static let defaultsKey = "reminderDelivery.\(AppConfig.indexName)"

    static var saved: ReminderDelivery {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(ReminderDelivery.init) ?? .notifications
    }
}

extension AppModel {
    func startIntegrations() {
        #if os(iOS)
        // An extension added something while the app was running.
        DarwinNotification.observe(SharedInbox.didChangeNotification) { [weak self] in
            self?.applySharedInbox()
        }
        #endif
        applySharedInbox()
        if reminderDelivery == .mirror { remindersMirror.startObserving() }
    }

    /// Recomputes everything derived from the index that lives outside the app: the widgets' snapshot,
    /// Spotlight, the Apple Reminders list. Runs after edits and sync passes (debounced with reminders).
    func updateIntegrations() async {
        writeWidgetSnapshot()
        await updateSpotlight()
        await updateReminderMirror()
    }

    /// The index was emptied (rebuild, another folder): forget what was handed to the system.
    func indexWasErased() {
        closeLockedNotes()
        spotlightDay = nil
        Task { try? await spotlight.reset() }
    }

    // MARK: - Deep links

    /// Shows what a link, a widget, Spotlight or a shortcut asked for.
    func open(_ link: DeepLink) {
        switch link {
        case .note(let id): pendingOpen = .note(id)
        case .todo(let id): pendingOpen = .todo(id)
        case .newNote:
            guard let id = createNote(in: nil) else { return }
            pendingOpen = .note(id)
        case .daily:
            guard let id = dailyNoteID() else { return }
            pendingOpen = .note(id)
        case .list, .search, .newTodo:
            pendingLink = link
        }
        #if os(macOS)
        if link == .newTodo {
            pendingLink = nil
            MacIntegration.shared.capture?.show()
        } else {
            MacIntegration.shared.showMainWindow()
        }
        #endif
    }

    func open(url: URL) {
        if let link = DeepLink(url: FormerName.current(url)) { open(link) }
    }

    /// A Spotlight result was opened.
    func open(userActivity activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType,
              let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "note": open(.note(parts[1]))
        case "todo": open(.todo(parts[1]))
        default: break
        }
    }

    /// The link to a record, in this build's scheme.
    func link(to item: DetailItem) -> URL {
        switch item {
        case .note(let id): DeepLink.note(id).url(scheme: BuildInfo.urlScheme)
        case .todo(let id): DeepLink.todo(id).url(scheme: BuildInfo.urlScheme)
        }
    }

    // MARK: - Spotlight

    /// Reads every note and todo, so only if something changed since the last time.
    func updateSpotlight() async {
        let today = LocalDate.today()
        guard hasFolder, spotlightDay != today else { return }
        // Before reading: what changes from here on is for the next time.
        spotlightDay = today
        let notes = (try? store.context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        let todos = (try? store.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        var records = notes.map {
            SpotlightRecord(key: "note/\($0.recordID)", title: $0.title.orUntitled(), text: $0.plainText, keywords: $0.tagNames, updated: $0.updated)
        }
        records += todos.map { t in
            var text = [t.notes, t.commentText].filter { !$0.isEmpty }.joined(separator: "\n")
            if let d = t.deadlineDate { text = String(localized: "Due \(d.displayText)") + (text.isEmpty ? "" : "\n" + text) }
            if !t.isOpen { text = String(localized: "Completed") + (text.isEmpty ? "" : "\n" + text) }
            return SpotlightRecord(key: "todo/\(t.recordID)", title: t.title.orUntitled(), text: text, keywords: t.tagNames, updated: t.updated)
        }
        do {
            try await spotlight.update(records)
        } catch {
            spotlightDay = nil
        }
    }

    // MARK: - Widgets

    func writeWidgetSnapshot() {
        #if os(iOS)
        guard let snapshot = try? store.widgetSnapshot(hasFolder: hasFolder) else { return }
        if (try? snapshot.save()) == true {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }

    // MARK: - Actions queued by extensions

    /// Applies what the share sheet and widget buttons left in the App Group.
    func applySharedInbox() {
        guard !drainingInbox, let inbox = SharedInbox.appGroup() else { return }
        drainingInbox = true
        defer { drainingInbox = false }
        let pending = inbox.pending()
        guard !pending.isEmpty else { return }
        for item in pending {
            switch item.action {
            case .addTodo(let title, let notes, let parse):
                addSharedTodo(title: title, notes: notes, parse: parse)
            case .createNote(let title, let body):
                perform { try store.save(Note(title: title, body: body.isEmpty || body.hasSuffix("\n") ? body : body + "\n")) }
            case .completeTodo(let id):
                if let todo = try? store.record(Todo.self, id: id), todo.status.isOpen {
                    update(Todo.self, id: id) { $0.setStatus(.done) }
                }
            }
            inbox.remove(item.id)
        }
        scheduleSync(after: .milliseconds(300))
    }

    private func addSharedTodo(title: String, notes: String, parse: Bool) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(localized: "Shared item") : title
        let id: String?
        if parse {
            id = createTodo(title: text, in: .smart(.inbox))
        } else {
            do {
                let todo = Todo(title: text, order: try store.orderAfterLast(TodoItem.self, key: \.order))
                try store.save(todo)
                id = todo.id
            } catch {
                report(error)
                id = nil
            }
        }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id, !notes.isEmpty {
            update(Todo.self, id: id) { $0.body = notes + "\n" }
        }
    }

    // MARK: - Apple Reminders

    func makeRemindersMirror() -> RemindersMirror {
        let mirror = RemindersMirror(
            listName: AppConfig.remindersListName,
            scheme: BuildInfo.urlScheme,
            stateURL: AppConfig.supportDirectory.appending(path: "RemindersMirror-\(AppConfig.indexName).json")
        )
        mirror.setTodoDone = { [weak self] id, done in
            self?.update(Todo.self, id: id) { $0.setStatus(done ? .done : .todo) }
        }
        mirror.onStoreChanged = { [weak self] in
            self?.scheduleReminderUpdate(after: .seconds(1))
        }
        return mirror
    }

    func updateReminderMirror() async {
        // Only once the folder has been read: an empty or half-built index would look like
        // "every todo was deleted" and empty the list.
        guard reminderDelivery == .mirror, hasFolder, lastReport != nil, !store.isEmpty else { return }
        guard remindersMirror.access == .granted else {
            mirrorProblem = Self.noRemindersAccess
            return
        }
        let todos = ((try? store.todosForReminderMirror()) ?? []).map { $0.mirrored(defaultTime: AppConfig.defaultReminderTime) }
        do {
            try await remindersMirror.run(todos: todos)
            mirrorProblem = nil
        } catch {
            mirrorProblem = error.localizedDescription
        }
    }

    static var noRemindersAccess: String {
        #if os(macOS)
        String(localized: "Tod has no access to Reminders. Allow it in System Settings ▸ Privacy & Security ▸ Reminders.")
        #else
        String(localized: "Tod has no access to Reminders. Allow it in Settings ▸ Privacy & Security ▸ Reminders.")
        #endif
    }

    func reminderDeliveryChanged(from old: ReminderDelivery) {
        guard reminderDelivery != old else { return }
        UserDefaults.standard.set(reminderDelivery.rawValue, forKey: ReminderDelivery.defaultsKey)
        mirrorProblem = nil
        if reminderDelivery == .mirror {
            remindersMirror.startObserving()
            Task {
                if await remindersMirror.requestAccess() {
                    scheduleReminderUpdate(after: .zero)
                } else {
                    mirrorProblem = Self.noRemindersAccess
                }
            }
        } else {
            remindersMirror.stopObserving()
        }
        // Turns Tod's own notifications on or off.
        scheduleReminderUpdate(after: .zero)
    }

    // MARK: - Background refresh (iOS)

    #if os(iOS)
    /// Asks iOS for a moment in the background later, to sync and refresh the widgets. iOS decides when.
    /// Not on the main thread, as handing in the request can take a while.
    @concurrent nonisolated static func scheduleBackgroundRefresh() async {
        let request = BGAppRefreshTaskRequest(identifier: AppConfig.refreshTaskID)
        request.earliestBeginDate = .now.addingTimeInterval(20 * 60)
        try? await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    /// The background refresh: apply queued actions, sync, update reminders and widgets.
    func backgroundRefresh() async {
        await Self.scheduleBackgroundRefresh()
        applySharedInbox()
        await syncNow(automatic: true)
        await updateReminders()
        await updateIntegrations()
    }
    #endif
}
