import Foundation
import NotebookCore
import NotebookData
import NotebookEditor
import NotebookServices
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Locked notes: entering the password, locking again, encrypting attachments, and a new password.
//
// The password opens all locked notes at once. They are locked again by hand, when the device is locked or sleeps,
// and some time after the app was last used.

extension AppModel {
    /// How long locked notes stay open while the app is not in use.
    static let openWhileUnused: TimeInterval = 5 * 60

    // MARK: Password

    /// Opens the locked notes. - Parameter noteID: the one to be read.
    func unlockNotes(password: String, for noteID: String? = nil) async throws {
        defer { notesWereOpened() }
        try await store.unlockNotes(password: password, for: noteID)
    }

    func createNotePassword(_ password: String) async throws {
        // Made on another device, and not here yet: a second password would open none of the notes locked so far.
        guard try store.noteKeyIDs().isEmpty else { throw NoteLockError.noPassword }
        try await store.createNotePassword(password)
        notesWereOpened()
    }

    func changeNotePassword(from current: String, to new: String) async throws {
        defer { notesWereOpened() }
        try await store.changeNotePassword(from: current, to: new)
    }

    /// Whether this device keeps the key, so that a forgotten password can be replaced here.
    var canResetNotePassword: Bool {
        let ids = (try? store.noteKeyIDs()) ?? []
        return !ids.isEmpty && ids.contains(where: noteKeychain.contains)
    }

    /// A new password without the current one, once the device has made sure who is asking.
    func resetNotePassword(to new: String) async throws {
        #if os(macOS)
        let reason = String(localized: "set a new password for your locked notes") // After “Tod is trying to”.
        #else
        let reason = String(localized: "Set a new password for your locked notes.")
        #endif
        let keys = try await noteKeychain.keys(try store.noteKeyIDs(), reason: reason)
        guard !keys.isEmpty else { throw NoteLockError.noPassword }
        try await store.resetNotePassword(to: new, with: keys)
        notesWereOpened()
    }

    // MARK: Open and locked again

    /// The notes are being read or written: they stay open a while longer.
    func notesInUse() { notesLastUsed = .now }

    private func notesWereOpened() {
        guard store.vault.isOpen else { return }
        notesInUse()
        // For a forgotten password. Off the main thread, as a Mac's keychain may ask something.
        let keychain = noteKeychain, keys = store.vault.openKeys
        Task.detached(priority: .utility) { for key in keys { try? keychain.remember(key) } }
        lockTimer?.cancel()
        lockTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                if Self.isInUse { notesInUse() } else { lockUnusedNotes() }
            }
        }
    }

    private static var isInUse: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    /// Locks the notes if the app was away for long. Also asked when it comes back: iOS stops timers of suspended apps.
    func lockUnusedNotes() {
        if store.vault.isOpen, Date.now.timeIntervalSince(notesLastUsed) > Self.openWhileUnused { closeLockedNotes() }
    }

    /// Locks all locked notes again. What was typed last is saved first.
    func closeLockedNotes() {
        guard store.vault.isOpen else { return }
        for editor in openEditors.allObjects { editor.flush() }
        lockTimer?.cancel()
        store.vault.close()
        Task.detached(priority: .utility) { AttachmentFiles.removeOpenedCopies() }
    }

    /// Locks the notes along with the device. Called once.
    func watchForDeviceLock() {
        AttachmentFiles.removeOpenedCopies()
        #if os(macOS)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.closeLockedNotes() } }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeLockedNotes() }
        }
        #else
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeLockedNotes() }
        }
        #endif
    }

    #if os(iOS)
    /// Keeps the app running a moment after it left the screen while notes are open. Locking the device is
    /// announced only about ten seconds later, and a suspended app would not hear of it.
    func waitForDeviceLock() {
        guard store.vault.isOpen else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "Lock notes with the device") { end() }
        Task {
            try? await Task.sleep(for: .seconds(20))
            end()
        }
    }
    #endif

    // MARK: Locking a note

    /// Locks notes, asking for the password (or for a first one) if that is needed.
    func lockNotes(_ ids: [String], shell: ShellState) {
        withPassword(shell) { [weak self] in
            await self?.convert(ids) { try await $0.encrypt(note: $1) }
            // Locked is locked: the text goes from the screen right away.
            self?.closeLockedNotes()
        }
    }

    /// Makes locked notes ordinary ones, asking for the password if that is needed.
    func removeLocks(_ ids: [String], shell: ShellState) {
        withPassword(shell) { [weak self] in
            await self?.convert(ids) { try await $0.decrypt(note: $1) }
        }
    }

    private func withPassword(_ shell: ShellState, _ action: @escaping @MainActor () async -> Void) {
        if store.vault.isOpen, (try? store.lockingKey()) != nil {
            Task { await action() }
        } else {
            shell.passwordPrompt = PasswordPrompt(kind: store.hasNotePassword ? .enter : .create) { Task { await action() } }
        }
    }

    private func convert(_ ids: [String], _ change: (AppModel, String) async throws -> Void) async {
        for editor in openEditors.allObjects { editor.flush() }
        do {
            for id in ids { try await change(self, id) }
        } catch {
            report(error)
        }
    }

    private func encrypt(note id: String) async throws {
        guard try !store.isLocked(note: id), let key = try store.lockingKey() else { return }
        // Before anything is written.
        guard try store.record(Note.self, id: id)?.template == nil else { throw NoteLockError.isTemplate }
        let subdirectory = try store.attachmentDirectory(ofNote: id)
        try await convertAttachments(of: id) { try AttachmentFiles.seal($0, with: key, in: $1, subdirectory: subdirectory) } save: { try store.lockNote(id: id, attachments: $0) }
    }

    private func decrypt(note id: String) async throws {
        guard try store.isLocked(note: id) else { return }
        guard try store.key(ofNote: id) != nil else { throw NoteLockError.otherPassword }
        let keys = store.vault.openKeys
        let subdirectory = try store.attachmentDirectory(ofNote: id)
        let shownNames = try store.record(Note.self, id: id).flatMap(store.readableText).map(AttachmentPath.shownNames) ?? [:]
        try await convertAttachments(of: id) { try AttachmentFiles.unseal($0, with: keys, in: $1, subdirectory: subdirectory, shownNames: shownNames) } save: { try store.removeLock(id: id, attachments: $0) }
    }

    /// Copies the note's files, encrypted or decrypted; points the note at the copies; then deletes the ones it had.
    private func convertAttachments(of id: String, _ copy: @escaping @Sendable (Set<String>, URL) throws -> [String: String],
                                    save: ([String: String]) throws -> Void) async throws {
        let names = try store.attachments(of: RecordPath(.note, id))
        guard let root = folderURL, !names.isEmpty else { return try save([:]) }
        busyMessage = String(localized: "Working on the note’s files…")
        defer { busyMessage = nil }
        let copies = try await Task.detached(priority: .userInitiated) { try copy(names, root) }.value
        do {
            try save(copies)
        } catch {
            await Task.detached { AttachmentFiles.remove(Set(copies.values), in: root) }.value
            throw error
        }
        let unused = try store.unusedAttachments(among: Set(copies.keys)) ?? []
        // The note's own file goes first, so that the folder never has a note whose files are gone.
        await syncNow(automatic: true)
        await Task.detached { AttachmentFiles.remove(unused, in: root) }.value
        scheduleSync(after: AppConfig.writeDebounce)
    }

    // MARK: Attachments

    /// Decrypts the files of locked notes for the editor, with the keys that are open now.
    var attachmentOpener: @Sendable (Data) -> Data? {
        let keys = store.vault.openKeys
        return { try? AttachmentFiles.open($0, with: keys) }
    }

    /// A file Quick Look can show: a decrypted copy for one of a locked note, which goes when the notes are locked again.
    func readableAttachment(_ url: URL) async -> URL? {
        guard AttachmentPath.isLocked(fileName: url.lastPathComponent) else { return url }
        let keys = store.vault.openKeys
        do {
            return try await Task.detached(priority: .userInitiated) { try AttachmentFiles.openedCopy(of: url, with: keys) }.value
        } catch {
            report(error)
            return nil
        }
    }
}
