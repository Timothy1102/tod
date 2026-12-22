import SwiftUI

/// Asks for a name (new folder, rename project, …) in an alert with a text field.
struct NamePrompt: Identifiable {
    let id = UUID()
    var title: LocalizedStringKey
    var initial = ""
    var confirm: LocalizedStringKey = "Save"
    let action: (String) -> Void
}

/// Asks before a destructive action.
struct ConfirmPrompt: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirm: LocalizedStringKey = "Delete"
    var isDestructive = true
    let action: () -> Void
}

/// Prompts shared by every screen that can create, rename or delete things.
@MainActor
@Observable
final class PromptState {
    var name: NamePrompt?
    var confirm: ConfirmPrompt?
    /// The saved filter being made or edited.
    var filter: FilterDraft?
}

private struct PromptsModifier: ViewModifier {
    @Bindable var prompts: PromptState
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert(
                prompts.name?.title ?? "",
                isPresented: Binding(get: { prompts.name != nil }, set: { if !$0 { prompts.name = nil } }),
                presenting: prompts.name
            ) { prompt in
                TextField("Name", text: $text)
                Button("Cancel", role: .cancel) {}
                Button(prompt.confirm) {
                    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { prompt.action(name) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .onChange(of: prompts.name?.id) { text = prompts.name?.initial ?? "" }
            .confirmationDialog(
                prompts.confirm?.title ?? "",
                isPresented: Binding(get: { prompts.confirm != nil }, set: { if !$0 { prompts.confirm = nil } }),
                titleVisibility: .visible,
                presenting: prompts.confirm
            ) { prompt in
                Button(prompt.confirm, role: prompt.isDestructive ? .destructive : nil, action: prompt.action)
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                Text(prompt.message)
            }
            // In the background: a second `.sheet` next to the window's own would not present.
            .background {
                Color.clear.sheet(item: $prompts.filter) { FilterEditor($0) }
            }
    }
}

extension View {
    /// Attach once near the root of a window; children reach `PromptState` through the environment.
    func prompts(_ state: PromptState) -> some View {
        modifier(PromptsModifier(prompts: state)).environment(state)
    }
}
