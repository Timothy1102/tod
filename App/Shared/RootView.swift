import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.hasFolder {
                #if os(macOS)
                MacShell()
                #else
                PhoneShell()
                #endif
            } else {
                OnboardingView()
            }
        }
        .fileImporter(isPresented: $model.isPickingFolder, allowedContentTypes: [.folder], onCompletion: model.handlePickedFolder)
        .alert("Folder not changed", isPresented: Binding(get: { model.hasFolder && model.folderError != nil }, set: { if !$0 { model.folderError = nil } })) {
            Button("OK") { model.folderError = nil }
        } message: {
            Text(model.folderError ?? "")
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        // A sync pass found many records gone from the folder at once: ask before removing them here.
        .alert(
            "\(model.massDeletion ?? 0) items are missing from the folder",
            isPresented: Binding(get: { model.massDeletion != nil }, set: { if !$0 && model.massDeletion != nil { model.keepMissingRecords() } })
        ) {
            Button("Keep Them Here", role: .cancel) { model.keepMissingRecords() }
            Button("Remove Them Here", role: .destructive) { model.confirmMassDeletion() }
        } message: {
            Text("They were deleted on another device, or the folder is incomplete (still downloading, moved, or a different folder). If you didn’t delete them, keep them: syncing pauses until you choose Sync Now.")
        }
    }
}

/// First launch: pick the sync folder in iCloud Drive (once per device).
struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Choose your notebook folder")
                .font(.title2.bold())
            Text(explanation)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            Button("Choose Folder…") { model.isPickingFolder = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if let error = model.folderError {
                Text(error)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            if case .failed(let message) = model.status {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var explanation: String {
        var text = String(localized: "Create a folder in iCloud Drive (for example “Notebook”) and pick it here on each device. Your notes and todos are stored in it as plain Markdown files.")
        if let suffix = AppConfig.requiredFolderSuffix {
            text += "\n\n" + String(localized: "This is a development build: use a separate folder whose name ends in “\(suffix)”.")
        }
        return text
    }
}
