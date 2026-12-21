import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hasFolder {
            DebugBrowserView()
        } else {
            OnboardingView()
        }
    }
}

/// First launch: pick the sync folder in iCloud Drive (once per device).
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var error: String?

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
            Button("Choose Folder…") { picking = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if let error {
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
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do {
                try model.choose(folder: try result.get())
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var explanation: String {
        var text = String(localized: "Create a folder in iCloud Drive (for example “Notebook”) and pick it here on each device. Your notes and todos are stored in it as plain Markdown files.")
        if let suffix = AppConfig.requiredFolderSuffix {
            text += "\n\n" + String(localized: "This is a development build: use a separate folder whose name ends in “\(suffix)”.")
        }
        return text
    }
}

/// Shows sync state in a toolbar.
struct SyncStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            switch model.status {
            case .noFolder:
                Image(systemName: "folder.badge.questionmark")
            case .syncing:
                ProgressView().controlSize(.small)
            case .idle(let last):
                Image(systemName: "checkmark.icloud")
                if let last {
                    Text(last, style: .time).font(.caption).foregroundStyle(.secondary)
                }
            case .failed(let message):
                Image(systemName: "exclamationmark.icloud")
                    .foregroundStyle(.orange)
                    .help(message)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch model.status {
        case .noFolder: String(localized: "No sync folder")
        case .syncing: String(localized: "Syncing")
        case .idle: String(localized: "Synced")
        case .failed(let m): String(localized: "Sync problem: \(m)")
        }
    }
}
