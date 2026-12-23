import NotebookCore
import NotebookData
import NotebookServices
import SwiftUI

/// Something that needs the password for locked notes, or a new one.
struct PasswordPrompt: Identifiable {
    enum Kind {
        /// The first password.
        case create
        case enter
        /// Another password, knowing the current one or not.
        case reset
    }

    let id = UUID()
    var kind: Kind
    /// What to do once the notes are open. Not called if the sheet is cancelled.
    var then: @MainActor () -> Void = {}
}

/// Shows the window's password sheet. Attach once near the root of a window.
struct AsksForNotePassword: ViewModifier {
    @Bindable var shell: ShellState

    func body(content: Content) -> some View {
        // In the background: a second `.sheet` next to the window's own would not present.
        content.background {
            Color.clear.sheet(item: $shell.passwordPrompt) { PasswordSheet(prompt: $0) }
        }
    }
}

/// Chooses, asks for or replaces the password for locked notes.
struct PasswordSheet: View {
    let prompt: PasswordPrompt
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: PasswordPrompt.Kind
    @State private var current = ""
    @State private var new = ""
    @State private var repeated = ""
    /// The device checks who is asking, instead of the current password.
    @State private var forgotten = false
    @State private var error: String?
    @State private var isWorking = false
    @FocusState private var focus: Field?

    private enum Field { case current, new, repeated }

    static let shortest = 4

    init(prompt: PasswordPrompt) {
        self.prompt = prompt
        _kind = State(initialValue: prompt.kind)
    }

    var body: some View {
        NavigationStack {
            CardForm {
                Section {
                    if kind == .enter || (kind == .reset && !forgotten) {
                        field(kind == .enter ? "Password" : "Current Password", $current, .current)
                    }
                    if kind == .reset && forgotten {
                        Label(Self.deviceCheckText, systemImage: "person.badge.key").foregroundStyle(.secondary)
                    }
                    if kind != .enter {
                        field("New Password", $new, .new)
                        field("New Password Again", $repeated, .repeated)
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.callout) }
                } footer: {
                    Text(footer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if kind != .create, !forgotten { forgottenSection }
            }
            .formStyle(.grouped)
            .disabled(isWorking)
            .navigationTitle(title)
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(kind == .enter ? "Unlock" : "Save", action: submit).disabled(!isComplete)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: kind == .enter ? 240 : 340)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .interactiveDismissDisabled(isWorking)
        .onAppear { focus = kind == .create ? .new : .current }
    }

    @ViewBuilder private var forgottenSection: some View {
        Section {
            if model.canResetNotePassword {
                Button("Forgot the Password?") {
                    kind = .reset
                    forgotten = true
                    error = nil
                    focus = .new
                }
            } else {
                Text("Forgot it? On a device where you have entered it before, you can set a new one in the settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ title: LocalizedStringKey, _ text: Binding<String>, _ field: Field) -> some View {
        SecureField(title, text: text)
            .accessibilityLabel(title)
            .focused($focus, equals: field)
            #if os(iOS)
            // Without this iOS offers to make up a password for a website.
            .textContentType(field == .current ? .password : .oneTimeCode)
            .submitLabel(field == .new ? .next : .done)
            #endif
            .onSubmit {
                if field == .new || (field == .current && kind == .reset) {
                    focus = field == .new ? .repeated : .new
                } else {
                    submit()
                }
            }
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .create: "Create Password"
        case .enter: "Enter Password"
        case .reset: "Reset Password"
        }
    }

    private var footer: String {
        switch kind {
        case .create: String(localized: "One password opens all your locked notes, on every device. At least \(Self.shortest) characters; a longer one is harder to guess. Copies that iCloud Drive or a backup made of your notes before are not changed.")
        case .enter: String(localized: "The password for your locked notes.")
        case .reset: String(localized: "It opens all your locked notes from now on, on every device.")
        }
    }

    static var deviceCheckText: String {
        #if os(macOS)
        String(localized: "When you save, your Mac asks for Touch ID or its password.")
        #else
        String(localized: "When you save, your device asks for Face ID or its passcode.")
        #endif
    }

    private var isComplete: Bool {
        switch kind {
        case .enter: !current.isEmpty
        case .create: !new.isEmpty && !repeated.isEmpty
        case .reset: !new.isEmpty && !repeated.isEmpty && (forgotten || !current.isEmpty)
        }
    }

    private func submit() {
        guard isComplete, !isWorking else { return }
        if kind != .enter {
            guard new.count >= Self.shortest else {
                error = String(localized: "Use at least \(Self.shortest) characters.")
                focus = .new
                return
            }
            guard new == repeated else {
                error = String(localized: "The two new passwords are not the same.")
                repeated = ""
                focus = .repeated
                return
            }
        }
        error = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch kind {
                case .create: try await model.createNotePassword(new)
                case .enter: try await model.unlockNotes(password: current)
                case .reset where forgotten: try await model.resetNotePassword(to: new)
                case .reset: try await model.changeNotePassword(from: current, to: new)
                }
                dismiss()
                prompt.then()
            } catch NoteKeychain.Error.cancelled {
                // They changed their mind, which needs no message.
            } catch {
                self.error = error.localizedDescription
                if error as? NoteLockError == .wrongPassword {
                    current = ""
                    // Once the field can be used again.
                    Task { focus = .current }
                }
            }
        }
    }
}

/// In place of a locked note: its title, and a field for the password.
struct LockedNoteView: View {
    let noteID: String
    let title: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false
    @FocusState private var focused: Bool

    var body: some View {
        // Scrolls when the keyboard or large text leaves too little room.
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(title.orUntitled()).font(.title2.bold()).multilineTextAlignment(.center)
                Text("This note is locked.").foregroundStyle(.secondary)
                SecureField("Password", text: $password)
                    .accessibilityLabel("Password")
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    #if os(iOS)
                    .textContentType(.password)
                    .submitLabel(.go)
                    #endif
                    .onSubmit(unlock)
                    .frame(maxWidth: 260)
                    .padding(.top, 6)
                if let error {
                    Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                Button(action: unlock) {
                    // Keeps its size while it works.
                    Text("Unlock").opacity(isWorking ? 0 : 1).overlay { if isWorking { ProgressView().controlSize(.small) } }
                        .frame(minWidth: 90)
                }
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty || isWorking)
                Button("Forgot Password?") { shell.passwordPrompt = PasswordPrompt(kind: .reset) }
                    .buttonStyle(.borderless)
                    .font(.callout)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.85 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { model.appearance.surfaces.page.ignoresSafeArea() }
        #if os(iOS)
        // On the Mac a list opens its first note by itself: the keyboard stays with the list there.
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            focused = true
        }
        #endif
    }

    private func unlock() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            defer { isWorking = false }
            do {
                try await model.unlockNotes(password: password, for: noteID)
            } catch {
                self.error = error.localizedDescription
                focused = true
            }
            password = ""
        }
    }
}

/// Hides an open locked note in the app switcher.
struct CoversWhenLeaving: ViewModifier {
    let isOn: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay {
            if isOn, scenePhase != .active {
                ZStack {
                    model.appearance.surfaces.page
                    Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        #else
        content
        #endif
    }
}

/// "Lock Note" or "Remove Lock" for menus.
struct LockMenuItems: View {
    let noteIDs: [String]
    let isLocked: Bool
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        if isLocked {
            Button("Remove Lock", systemImage: "lock.slash") { model.removeLocks(noteIDs, shell: shell) }
        } else {
            Button(noteIDs.count > 1 ? "Lock Notes" : "Lock Note", systemImage: "lock") { model.lockNotes(noteIDs, shell: shell) }
        }
    }
}

/// The password for locked notes. A section of a Form: the Mac's Settings and an iPhone sheet.
struct LockedNotesSection: View {
    @Environment(AppModel.self) private var model
    @State private var prompt: PasswordPrompt?

    var body: some View {
        // Read again when the vault opens or the sheet closes.
        let count = (try? model.store.lockedNoteCount()) ?? 0
        let hasPassword = model.store.hasNotePassword
        Section {
            LabeledContent("Locked Notes") { Text("\(count)").monospacedDigit() }
                // On one row: a sheet on the section would be one on each of its rows, and none would show.
                .sheet(item: $prompt) { PasswordSheet(prompt: $0) }
            if hasPassword {
                Button("Reset Password…") { ask(.reset) }
                if model.store.vault.isOpen {
                    Button("Lock All Now") { model.closeLockedNotes() }
                }
            } else {
                Button("Set Password…") { ask(.create) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Lock a note from its More menu. Its text, pictures and files are encrypted in your sync folder, on every device. The title, tags and todos made from its lines stay readable.")
                Text("One password opens all locked notes. They lock again when this device does, and five minutes after you leave Tod.")
                Text(resetText(hasPassword: hasPassword))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Leaves the notes as they were: locked, so that the new password is what opens them.
    private func ask(_ kind: PasswordPrompt.Kind) {
        let wasOpen = model.store.vault.isOpen
        prompt = PasswordPrompt(kind: kind) { if !wasOpen { model.closeLockedNotes() } }
    }

    private func resetText(hasPassword: Bool) -> String {
        guard hasPassword else { return String(localized: "Copies that iCloud Drive or a backup made of a note before you locked it are not changed.") }
        #if os(macOS)
        let check = String(localized: "Touch ID or this Mac’s password")
        #else
        let check = String(localized: "Face ID or this device’s passcode")
        #endif
        return model.canResetNotePassword
            ? String(localized: "If you forget the password, you can set a new one here with \(check).")
            : String(localized: "To be able to replace a forgotten password on this device, enter the password here once.")
    }
}

#if os(iOS)
/// "Locked Notes…" from the sync menu.
struct LockedNotesSheet: View {
    var body: some View {
        SheetFrame(title: "Locked Notes") {
            CardForm { LockedNotesSection() }
        }
    }
}
#endif
