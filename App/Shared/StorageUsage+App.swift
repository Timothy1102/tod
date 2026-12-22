import Foundation
import NotebookData
import NotebookServices
import NotebookShared
import SwiftUI

extension AppModel {
    /// Measures again in the background, so the sync menu can show the size as soon as it opens.
    func refreshStorage(after delay: Duration = .zero) {
        storageTask?.cancel()
        let folder = folderURL
        let database = store.container.configurations.first?.url
        storageTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let read = await Task.detached(priority: .utility) {
                var local = [AppConfig.supportDirectory]
                if let database { local += StorageUsage.databaseFiles(database) }
                // iPhone: what the widgets and the share extension read and write.
                if let shared = SharedContainer.url() { local.append(shared) }
                return StorageUsage.measure(folder: folder, local: local)
            }.value
            guard let self, !Task.isCancelled, read != storage else { return }
            storage = read
        }
    }
}

extension Int64 {
    /// "12.4 MB", as Finder and Files count.
    var fileSizeText: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

/// The total, and what it is made of. A section of a Form: the Mac's Settings and an iPhone sheet.
struct StorageSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            if let usage = model.storage {
                row("Total", usage.total).fontWeight(.semibold)
                row("Notes", usage.notes)
                row("Todos", usage.todos)
                row("Attachments", usage.attachments)
                row("Projects, Folders and Settings", usage.other)
                row("Search Index and Version History", usage.onDevice)
            } else {
                LabeledContent("Total") { ProgressView().controlSize(.small) }
            }
        } header: {
            // The iPhone sheet has it as its title.
            #if os(macOS)
            Text("Storage")
            #endif
        } footer: {
            Text(footer)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { model.refreshStorage() }
    }

    private func row(_ title: LocalizedStringKey, _ bytes: Int64) -> some View {
        LabeledContent(title) { Text(bytes.fileSizeText).monospacedDigit() }
    }

    private var footer: String {
        var text = String(localized: "The search index and version history are on this device only. Everything else is in your sync folder.")
        if let usage = model.storage, usage.inCloudOnly > 0 {
            text += " " + String(localized: "\(usage.inCloudOnly.fileSizeText) of it is in iCloud and not downloaded to this device.")
        }
        if model.backup.isOn {
            text += " " + String(localized: "The backup copy is not counted.")
        }
        return text
    }
}

#if os(iOS)
/// "Storage" from the sync menu.
struct StorageSheet: View {
    var body: some View {
        SheetFrame(title: "Storage") {
            CardForm { StorageSection() }
        }
    }
}
#endif
