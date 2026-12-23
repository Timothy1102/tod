import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The small sync indicator: an icon plus a short status line, opening a menu with details and actions.
struct SyncStatusView: View {
    @Environment(AppModel.self) private var model
    /// Icon only (iPhone toolbar) or icon and text (Mac sidebar footer).
    var compact = false
    #if os(iOS)
    @State private var confirmingRebuild = false
    @State private var showingAppearance = false
    @State private var showingStorage = false
    @State private var showingLockedNotes = false
    #endif

    var body: some View {
        Menu {
            Section(model.folderName.map { String(localized: "Folder: \($0)") } ?? String(localized: "No folder")) {
                Text(detailText)
                if let r = model.lastReport, r.conflicts.count > 0 {
                    Text("\(r.conflicts.count) conflicts resolved in the last pass")
                }
                if let r = model.lastReport, !r.pendingDownloads.isEmpty {
                    Text("\(r.pendingDownloads.count) files still downloading from iCloud")
                }
                #if os(macOS)
                // What it is made of is in Settings ▸ Sync & Backup.
                if let storage = model.storage { Text("Storage used: \(storage.total.fileSizeText)") }
                #endif
            }
            if let failures = model.lastReport?.failures, !failures.isEmpty {
                Section("Not synced") {
                    ForEach(failures.keys.sorted().prefix(5), id: \.self) { path in
                        Text(path.relativePath)
                    }
                    if failures.count > 5 { Text("and \(failures.count - 5) more") }
                }
            }
            Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                Task { await model.syncNow() }
            }
            .disabled(!model.hasFolder)
            #if os(macOS)
            if let url = model.folderURL {
                Button("Show Folder in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            #endif
            #if os(iOS)
            Button("Change Folder…", systemImage: "folder.badge.gearshape") { model.isPickingFolder = true }
            #endif
            Section {
                Button("Import Markdown Files…", systemImage: "square.and.arrow.down.on.square") { model.requestImport() }
                    .disabled(!model.hasFolder)
                Button("Export a Tidy Copy…", systemImage: "square.and.arrow.up.on.square") { model.requestTidyExport() }
                    .disabled(!model.hasFolder)
                #if os(macOS)
                if model.backup.isOn {
                    Button("Back Up Now", systemImage: "externaldrive.badge.icloud") { Task { await model.backUpNow() } }
                        .disabled(model.backup.isRunning)
                }
                #endif
            }
            #if os(iOS)
            Section {
                ReminderDeliveryMenu()
                Button("Appearance…", systemImage: "paintpalette") { showingAppearance = true }
                Button("Locked Notes…", systemImage: "lock") { showingLockedNotes = true }
                Button { showingStorage = true } label: {
                    Label("Storage…", systemImage: "internaldrive")
                    if let storage = model.storage { Text(storage.total.fileSizeText) }
                }
            }
            #endif
            #if os(iOS)
            Divider()
            Button("Rebuild Index from Folder…", systemImage: "arrow.clockwise") { confirmingRebuild = true }
                .disabled(!model.hasFolder)
            #endif
        } label: {
            HStack(spacing: 6) {
                icon
                if !compact {
                    Text(shortText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .menuIndicator(.hidden)
        .fixedSize()
        #if os(iOS)
        .sheet(isPresented: $showingAppearance) { AppearanceSheet() }
        .sheet(isPresented: $showingStorage) { StorageSheet() }
        .sheet(isPresented: $showingLockedNotes) { LockedNotesSheet() }
        .modifier(ConfirmsRebuild(isPresented: $confirmingRebuild))
        #endif
        .accessibilityLabel(Text("Sync status: \(shortText)"))
        .help(detailText)
    }

    @ViewBuilder private var icon: some View {
        switch model.status {
        case .noFolder:
            Image(systemName: "folder.badge.questionmark")
        case .syncing:
            Image(systemName: "arrow.triangle.2.circlepath.icloud")
                .symbolEffect(.rotate, isActive: true)
        case .idle where model.pendingChanges > 0:
            Image(systemName: "icloud.and.arrow.up")
        case .idle:
            Image(systemName: "checkmark.icloud")
        case .failed where model.syncPaused:
            Image(systemName: "pause.circle").foregroundStyle(.orange)
        case .failed:
            Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
        }
    }

    private var shortText: String {
        switch model.status {
        case .noFolder: String(localized: "No folder")
        case .syncing: String(localized: "Syncing…")
        case .idle where model.pendingChanges > 0: String(localized: "\(model.pendingChanges) waiting")
        case .idle(let last?): String(localized: "Synced \(last.formatted(date: .omitted, time: .shortened))")
        case .idle(nil): String(localized: "Synced")
        case .failed where model.syncPaused: String(localized: "Sync paused")
        case .failed: String(localized: "Sync problem")
        }
    }

    private var detailText: String {
        switch model.status {
        case .noFolder: return String(localized: "Choose a folder to start syncing.")
        case .syncing: return String(localized: "Reading and writing files…")
        case .idle(let last):
            var parts: [String] = []
            if let last { parts.append(String(localized: "Last synced \(last.formatted(.relative(presentation: .named)))")) }
            parts.append(model.pendingChanges == 0
                ? String(localized: "All changes are in the folder.")
                : String(localized: "\(model.pendingChanges) changes not yet written."))
            return parts.joined(separator: ". ")
        case .failed(let message): return message
        }
    }
}

/// The question before the index is rebuilt.
struct ConfirmsRebuild: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog("Rebuild the index?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Rebuild") { Task { await model.rebuildIndex() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tod forgets what it has stored on this device and reads every note and todo again from the folder. Your files are not changed. Use this if something looks out of date.")
        }
    }
}
