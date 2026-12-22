import Foundation
import NotebookCore
import UserNotifications

/// Local notifications for todo reminders, scheduled on each device from its own index (PLAN.md 9.2).
///
/// `update(_:)` makes the pending notifications match a plan: it only removes and adds what differs,
/// so it is cheap to call after every change and every sync.
@MainActor
public final class ReminderNotifications: NSObject {
    public enum Action: String, Sendable {
        /// The notification itself was tapped.
        case open
        case complete
        case snooze = "snooze-1h"
        case tomorrow
    }

    /// What to show for one planned reminder.
    public struct Content: Sendable, Hashable {
        public var title: String
        public var body: String
        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    static let category = "todo-reminder"
    static let prefix = "todo."

    /// Called for a tap or an action button. Edits made here should be synced before returning,
    /// because iOS may suspend the app again as soon as it returns.
    public var onAction: (@MainActor (Action, _ todoID: String, _ rule: Int) async -> Void)?

    private let center = UNUserNotificationCenter.current()

    public override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [
                    UNNotificationAction(identifier: Action.complete.rawValue, title: String(localized: "Complete"),
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark.circle")),
                    UNNotificationAction(identifier: Action.snooze.rawValue, title: String(localized: "Snooze 1 Hour"),
                                         icon: UNNotificationActionIcon(systemImageName: "clock")),
                    UNNotificationAction(identifier: Action.tomorrow.rawValue, title: String(localized: "Tomorrow"),
                                         icon: UNNotificationActionIcon(systemImageName: "sunrise")),
                ],
                intentIdentifiers: []
            ),
        ])
    }

    /// Whether notifications may be shown. Asks the first time (and only then) if `ask` is set.
    public func isAllowed(ask: Bool) async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            guard ask else { return false }
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return false
        }
    }

    /// Whether the user turned notifications off for the app in System Settings.
    public var isDenied: Bool {
        get async { await center.notificationSettings().authorizationStatus == .denied }
    }

    /// Whether the user has not been asked yet, so no reminder can alert.
    public var isUndecided: Bool {
        get async { await center.notificationSettings().authorizationStatus == .notDetermined }
    }

    /// Makes the pending reminder notifications exactly `plan`. Never asks for permission: the app does, when a
    /// reminder is set on this device, so the question comes with its reason. Delivered notifications of todos
    /// not in `liveTodoIDs` (completed or deleted since) are cleared from Notification Center.
    public func update(_ plan: [(PlannedReminder, Content)], liveTodoIDs: Set<String>, calendar: Calendar = .current) async {
        let pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(Self.prefix) }
        var wanted: [String: (PlannedReminder, Content)] = [:]
        for item in plan { wanted[item.0.identifier] = item }

        var stale: [String] = []
        var have = Set<String>()
        for request in pending {
            if let (_, content) = wanted[request.identifier],
               request.content.title == content.title, request.content.body == content.body {
                have.insert(request.identifier)
            } else {
                stale.append(request.identifier)
            }
        }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }

        if !wanted.isEmpty, await isAllowed(ask: false) {
            for (id, (reminder, content)) in wanted where !have.contains(id) {
                let c = UNMutableNotificationContent()
                c.title = content.title
                c.body = content.body
                c.sound = .default
                c.categoryIdentifier = Self.category
                c.threadIdentifier = reminder.todoID
                c.userInfo = ["todo": reminder.todoID]
                let when = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
                let request = UNNotificationRequest(identifier: id, content: c,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
                try? await center.add(request)
            }
        }

        let delivered = await center.deliveredNotifications()
        let gone = delivered.map(\.request.identifier).filter { id in
            guard let parsed = PlannedReminder.parse(identifier: id) else { return false }
            return !liveTodoIDs.contains(parsed.todoID)
        }
        if !gone.isEmpty { center.removeDeliveredNotifications(withIdentifiers: gone) }
    }

    /// Identifiers of the pending reminder notifications (for checks and debugging).
    public func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }.sorted()
    }
}

extension ReminderNotifications: UNUserNotificationCenterDelegate {
    /// Show reminders while the app is in front, too.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        let identifier = response.notification.request.identifier
        let actionID = response.actionIdentifier
        guard let (todoID, rule) = PlannedReminder.parse(identifier: identifier) else { return }
        let action: Action? = switch actionID {
        case UNNotificationDefaultActionIdentifier: .open
        case UNNotificationDismissActionIdentifier: nil
        default: Action(rawValue: actionID)
        }
        guard let action else { return }
        await handle(action, todoID: todoID, rule: rule)
    }

    private func handle(_ action: Action, todoID: String, rule: Int) async {
        await onAction?(action, todoID, rule)
    }
}
