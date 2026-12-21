import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The small sync indicator: an icon plus a short status line, opening a menu with details and actions.
struct SyncStatusView: View {
    @Environment(AppModel.self) private var model
    /// Icon only (iPhone toolbar) or icon and text (Mac sidebar footer).
    var compact = false

    var body: some View {
        Menu {
            Section(model.folderName.map { String(localized: "Folder: \($0)") } ?? String(localized: "No folder")) {
                Text(detailText)
                if let r = model.lastReport, r.conflicts.count > 0 {
                    Text("\(r.conflicts.count) conflict(s) resolved in the last pass")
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
            Button("Change Folder…", systemImage: "folder.badge.gearshape") { model.isPickingFolder = true }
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
                : String(localized: "\(model.pendingChanges) change(s) not yet written."))
            return parts.joined(separator: ". ")
        case .failed(let message): return message
        }
    }
}
