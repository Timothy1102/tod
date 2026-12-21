import AppKit
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

/// Notebook ▸ Settings… on the Mac: the quick-capture hotkey, launch at login, the Dock icon, the folder.
struct MacSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MacIntegration.showsDockIconKey) private var showsDockIcon = true
    @State private var launchesAtLogin = false
    @State private var needsApproval = false
    @State private var loginError: String?

    var body: some View {
        Form {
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
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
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
