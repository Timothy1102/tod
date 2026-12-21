import SwiftUI
#if os(macOS)
import AppKit
#endif

extension ReminderDelivery {
    var title: LocalizedStringKey {
        switch self {
        case .notifications: "Notebook notifications"
        case .mirror: "Apple Reminders, mirrored from this device"
        case .elsewhere: "Apple Reminders, mirrored from another device"
        }
    }

    var shortTitle: LocalizedStringKey {
        switch self {
        case .notifications: "Notebook Notifications"
        case .mirror: "Mirror to Apple Reminders"
        case .elsewhere: "Apple Reminders (Other Device)"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .notifications:
            "This device shows its own notifications, with Complete, Snooze and Tomorrow buttons. A reminder added on another device alerts here only after this device has synced."
        case .mirror:
            "Todos with reminders are copied into the “\(AppConfig.remindersListName)” list in Apple Reminders. Its alerts reach every device signed in to your Apple Account, whether or not Notebook has run there. Completing in either app completes in both. Use this on one device only, ideally the Mac."
        case .elsewhere:
            "Another device copies reminders into Apple Reminders, which alerts here. Notebook shows no notifications of its own on this device, so nothing alerts twice."
        }
    }
}

#if os(macOS)
/// Mac Settings: how reminders alert.
struct ReminderDeliverySection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section("Reminders") {
            Picker("Alerts on this Mac", selection: $model.reminderDelivery) {
                ForEach(ReminderDelivery.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Text(model.reminderDelivery.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let problem = model.mirrorProblem {
                HStack {
                    Text(problem).font(.caption).foregroundStyle(.red)
                    Button("Open Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

#endif

/// iPhone: the same choice, inside the sync menu.
struct ReminderDeliveryMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Reminder Alerts", selection: $model.reminderDelivery) {
                ForEach(ReminderDelivery.allCases) { Text($0.shortTitle).tag($0) }
            }
            .pickerStyle(.inline)
            Text(model.reminderDelivery.explanation)
            if let problem = model.mirrorProblem {
                Text(problem)
            }
        } label: {
            Label("Reminder Alerts", systemImage: model.mirrorProblem == nil ? "bell" : "bell.badge")
        }
    }
}
