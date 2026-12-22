import NotebookCore
import NotebookData
import SwiftUI

/// What just happened, with a button to undo it or to go there: "Completed “…” · Undo". It goes by itself after a few seconds.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let text: String
    /// When a repeating todo is due again.
    var next: String?
    var button: LocalizedStringKey = "Undo"
    /// The todos it is about: it goes when they are opened again some other way.
    var todos: Set<String> = []
    /// Gets the navigation of the window or popup it is shown in.
    let action: @MainActor (ShellState) -> Void

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

extension AppModel {
    func show(_ new: Toast) {
        toast = new
        // Easy to miss with VoiceOver: it appears away from the focus and goes by itself.
        AccessibilityNotification.Announcement(new.text + (new.next.map { ". " + String(localized: "Next: \($0)") } ?? "")).post()
        Task { [weak self] in
            try? await Task.sleep(for: AppConfig.toastDuration)
            if let self, toast == new { toast = nil }
        }
    }
}

/// The current message, floating at the bottom of a window, the popup or the iPhone screen.
struct ToastView: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let toast = model.toast {
                HStack(spacing: 12) {
                    Image(systemName: toast.symbol).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(toast.text).lineLimit(1).truncationMode(.middle)
                        if let next = toast.next {
                            Label("Next: \(next)", systemImage: "repeat")
                                .labelStyle(CompactLabelStyle())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button(toast.button) {
                        model.toast = nil
                        toast.action(shell)
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                    .fixedSize()
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: Capsule())
                .frame(maxWidth: 520)
                // A long title must not make it touch the edges of the screen.
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .id(toast.id)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.toast)
    }
}
