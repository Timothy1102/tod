import SwiftUI

/// A todo opened in the main window: every field, in a dialog over the list, board or calendar.
/// Edits are saved as you make them, so there is only a way to close it (Done or Escape).
struct TodoDialog: View {
    let todoID: String
    @Environment(ShellState.self) private var shell
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TodoDetailView(todoID: todoID)
            Divider()
            HStack {
                Spacer()
                // Not the default button: Return adds a subtask or comment, and must not close the dialog.
                Button("Done") { shell.todoSheet = nil }
                    .keyboardShortcut(.cancelAction)
                    .help("Close (Esc)")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            // This bar has the keyboard at first. Otherwise the title would, all of it selected, and the next key
            // pressed would replace it. Not the whole dialog: around the fields, it keeps them from taking the focus back.
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            // After the window has given the focus to its first field.
            .onAppear { Task { isFocused = true } }
        }
        .frame(minWidth: 560, minHeight: 400, idealHeight: 640)
        // The dialog is a window of its own: the Todo menu's commands still act on its todo.
        .focusedSceneValue(\.shell, shell)
    }
}
