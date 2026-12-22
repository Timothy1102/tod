import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.hasFolder {
                #if os(macOS)
                MacShell()
                    // Smaller than this a note next to its list can't be read.
                    .frame(minWidth: 800, minHeight: 500)
                #else
                PhoneShell()
                #endif
            } else {
                OnboardingView()
            }
        }
        .fileImporter(isPresented: $model.isPickingFolder, allowedContentTypes: [.folder], onCompletion: model.handlePickedFolder)
        #if os(iOS)
        // notebook:// links (widgets, other apps) and Spotlight results. On the Mac they arrive
        // through the app delegate, so no new window is opened for them.
        .onOpenURL { model.open(url: $0) }
        .onContinueUserActivity(CSSearchableItemActionType) { model.open(userActivity: $0) }
        #endif
        // A second file importer on the same view would not present, so this one sits in the background.
        .background {
            Color.clear.fileImporter(
                isPresented: Binding(get: { model.filePicker != nil }, set: { if !$0 { model.filePicker = nil } }),
                allowedContentTypes: model.filePickerPurpose == .importSource ? [.folder, .plainText, .markdownText] : [.folder],
                allowsMultipleSelection: model.filePickerPurpose == .importSource
            ) { result in
                // The picker is already marked closed here, so its purpose comes from `filePickerPurpose`.
                model.handleFilePicker(model.filePickerPurpose, result)
            }
        }

        .overlay(alignment: .top) {
            if let busy = model.busyMessage {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.callout)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect()
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
        .alert(model.notice?.title ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }), presenting: model.notice) { notice in
            #if os(macOS)
            if let url = notice.reveal {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            #endif
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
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
            Image(.logo)
                .resizable()
                .scaledToFit()
                .frame(width: 88, height: 88)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            Text("Welcome to Tod")
                .font(.title.bold())
            Text("Your todos and notes in one place, on your Mac and iPhone. Add a todo the way you would say it, such as “Call Anna tomorrow 5pm”.")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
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
        .modifier(OnCanvas())
    }

    private var explanation: String {
        var text = String(localized: "To start, create a folder in iCloud Drive (for example “Tod”) and choose it here, on each device. Everything is kept in it as plain Markdown files, which stay yours.")
        if let suffix = AppConfig.requiredFolderSuffix {
            text += "\n\n" + String(localized: "This is a development build: use a separate folder whose name ends in “\(suffix)”.")
        }
        return text
    }
}
