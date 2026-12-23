import AppKit
import KeyboardShortcuts
import NotebookServices
import ServiceManagement
import SwiftUI

/// Tod ▸ Settings… on the Mac.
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
                    AdvancedSection()
                }
            }
            Tab("Reminders", systemImage: "bell") { SettingsPane { ReminderDeliverySection() } }
            Tab("Locked Notes", systemImage: "lock") { SettingsPane { LockedNotesSection() } }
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
            HStack {
                if let url = model.folderURL {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Spacer()
                Button(model.hasFolder ? "Change Folder…" : "Choose Folder…", action: choose)
            }
            if let error = model.folderError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func choose() {
        if let url = MacPanels.chooseFolder(
            title: String(localized: "Choose Sync Folder"),
            message: String(localized: "Choose the folder your notes and todos are stored in, the same one on each device."),
            prompt: String(localized: "Choose"), directory: model.folderURL?.deletingLastPathComponent()
        ) {
            model.handlePickedFolder(.success(url))
        }
    }
}

/// What is only needed when something is wrong.
private struct AdvancedSection: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    var body: some View {
        Section("Advanced") {
            LabeledContent {
                Button("Rebuild Index…") { confirming = true }
                    .disabled(!model.hasFolder)
            } label: {
                Text("Search index")
                Text("Reads every note and todo again from the folder, if something looks out of date.")
            }
        }
        .modifier(ConfirmsRebuild(isPresented: $confirming))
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
                Text("Opens a small window over any app. Type a todo, or press ⌘2 for a note, and press Return.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { launchesAtLogin }, set: setLaunchAtLogin))
                if needsApproval {
                    HStack {
                        Text("Allow Tod in System Settings ▸ General ▸ Login Items.")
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
                Text("Tod keeps running in the menu bar after you close its window, so your folder stays in sync.")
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
    /// Google Drive's folder for the account. What is in it takes Google Drive a while to say, so that is only asked
    /// once the folder is about to be chosen.
    @State private var googleDrive: URL?
    @State private var isLooking = false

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
                    Button("Change…", action: choose).disabled(isLooking)
                    Button("Stop", role: .destructive) { model.stopBackup() }
                }
            } else {
                HStack {
                    Text(googleDrive == nil ? "Not backing up." : "Not backing up. Google Drive was found on this Mac.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isLooking { ProgressView().controlSize(.small) }
                    Button("Choose Backup Folder…", action: choose)
                        .disabled(!model.hasFolder || isLooking)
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
        .task { googleDrive = await Task.detached { GoogleDriveLocation.account() }.value }
    }

    private var footer: String {
        var text = String(localized: "Keeps a copy of the sync folder in another folder, updated a few seconds after each change while Tod runs. Pick a folder in Google Drive for a second cloud copy. The copy is never read back.")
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
        guard !isLooking else { return }
        guard model.backup.folder == nil, let account = googleDrive else { return choose(in: model.backup.folder) }
        isLooking = true
        Task {
            // Google Drive may be asleep or offline: after three seconds its folder for the account has to do.
            let drive = await withTaskGroup(of: URL?.self) { group in
                group.addTask {
                    await withCheckedContinuation { done in
                        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: GoogleDriveLocation.myDrive()) }
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(3))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            isLooking = false
            choose(in: drive ?? account)
        }
    }

    private func choose(in directory: URL?) {
        let message = googleDrive == nil
            ? String(localized: "Choose where to keep the copy. A folder named like your sync folder is made inside it.")
            : String(localized: "Choose where to keep the copy, for example My Drive in Google Drive. A folder named like your sync folder is made inside it.")
        if let url = MacPanels.chooseFolder(title: String(localized: "Choose Backup Folder"), message: message,
                                            prompt: String(localized: "Back Up Here"), directory: directory) {
            model.chooseBackupFolder(url)
        }
    }
}
