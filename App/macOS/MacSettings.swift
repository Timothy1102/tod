import AppKit
import KeyboardShortcuts
import NotebookServices
import ServiceManagement
import SwiftUI

/// Notebook ▸ Settings… on the Mac.
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Appearance", systemImage: "paintpalette") { SettingsPane { AppearanceSections() } }
            Tab("Sync & Backup", systemImage: "arrow.triangle.2.circlepath.icloud") {
                SettingsPane {
                    SyncFolderSection()
                    StorageSection()
                    BackupSettingsSection()
                }
            }
            Tab("Reminders", systemImage: "bell") { SettingsPane { ReminderDeliverySection() } }
        }
    }
}

/// One tab: a form as tall as its content.
private struct SettingsPane<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form(content: content)
            .formStyle(.grouped)
            .frame(width: 480)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SyncFolderSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Sync Folder") {
            LabeledContent("Folder") {
                Text(model.folderURL?.path(percentEncoded: false) ?? String(localized: "None"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            if let url = model.folderURL {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }
}

/// The quick-capture hotkey, launch at login and the Dock icon.
private struct GeneralSettings: View {
    @AppStorage(MacIntegration.showsDockIconKey) private var showsDockIcon = true
    @State private var launchesAtLogin = false
    @State private var needsApproval = false
    @State private var loginError: String?

    var body: some View {
        SettingsPane {
            Section {
                KeyboardShortcuts.Recorder("Quick capture:", name: .quickCapture)
                Text("Opens a small window over any app. Type a todo (or press Tab for a note) and press Return.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { launchesAtLogin }, set: setLaunchAtLogin))
                if needsApproval {
                    HStack {
                        Text("Allow Notebook in System Settings ▸ General ▸ Login Items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Show in Dock when no window is open", isOn: $showsDockIcon)
                    .onChange(of: showsDockIcon) { MacIntegration.shared.updateActivationPolicy() }
                Text("Notebook keeps running in the menu bar after you close its window, so your folder stays in sync.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        launchesAtLogin = MacIntegration.shared.launchesAtLogin
        needsApproval = MacIntegration.shared.launchAtLoginNeedsApproval
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try MacIntegration.shared.setLaunchesAtLogin(on)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        refresh()
    }
}

/// The backup copy in Google Drive (or any folder), PLAN.md 7.4.
private struct BackupSettingsSection: View {
    @Environment(AppModel.self) private var model
    private let googleDrive = GoogleDriveLocation.myDrive()

    var body: some View {
        Section {
            if model.backup.isOn {
                LabeledContent("Copy") {
                    Text(model.backupDestination?.path(percentEncoded: false) ?? "")
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                }
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        if model.backup.isRunning { ProgressView().controlSize(.small) }
                        Text(statusText).foregroundStyle(.secondary)
                    }
                }
                if let held = model.backup.lastReport?.heldBackDeletions, held > 0 {
                    HStack {
                        Text("\(held) files are gone from the sync folder. They stay in the copy until you confirm.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Remove from Copy") { Task { await model.backUpNow(allowMassDeletion: true) } }
                            .controlSize(.small)
                    }
                }
                HStack {
                    Button("Back Up Now") { Task { await model.backUpNow() } }
                        .disabled(model.backup.isRunning || !model.hasFolder)
                    if let url = model.backupDestination {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    Spacer()
                    Button("Change…", action: choose)
                    Button("Stop", role: .destructive) { model.stopBackup() }
                }
            } else {
                HStack {
                    Text(googleDrive == nil ? "Not backing up." : "Not backing up. Google Drive was found on this Mac.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose Backup Folder…", action: choose)
                        .disabled(!model.hasFolder)
                }
            }
            if let error = model.backup.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("Backup")
        } footer: {
            Text(footer)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var footer: String {
        var text = String(localized: "Keeps a copy of the sync folder in another folder, updated a few seconds after each change while Notebook runs. Pick a folder in Google Drive for a second cloud copy. The copy is never read back.")
        if googleDrive == nil {
            text += " " + String(localized: "For Google Drive, install the free Google Drive for desktop app first.")
        }
        return text
    }

    private var statusText: String {
        if model.backup.isRunning { return String(localized: "Backing up…") }
        guard let last = model.backup.lastRun else {
            return model.backup.error == nil ? String(localized: "Waiting for the first backup") : String(localized: "Not backed up yet")
        }
        var text = String(localized: "Backed up \(last.formatted(.relative(presentation: .named)))")
        if let r = model.backup.lastReport, r.copied + r.removed > 0 {
            text += " · " + String(localized: "\(r.copied) copied, \(r.removed) removed")
        }
        if let r = model.backup.lastReport, r.waitingForDownload > 0 {
            text += " · " + String(localized: "\(r.waitingForDownload) waiting for iCloud")
        }
        return text
    }

    private func choose() {
        let message = googleDrive == nil
            ? String(localized: "Choose where to keep the copy. A folder named like your sync folder is made inside it.")
            : String(localized: "Choose where to keep the copy, for example My Drive in Google Drive. A folder named like your sync folder is made inside it.")
        if let url = MacPanels.chooseFolder(title: String(localized: "Choose Backup Folder"), message: message,
                                            prompt: String(localized: "Back Up Here"), directory: model.backup.folder ?? googleDrive) {
            model.chooseBackupFolder(url)
        }
    }
}
