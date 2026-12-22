import NotebookCore
import NotebookData
import SwiftUI

/// The surfaces of a board and calendar: cards stand out from the lane they lie in, light and dark.
enum BoardStyle {
    static let corner: CGFloat = 10
    static let gap: CGFloat = 8

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.19) : .white
    }

    static func lane(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.045)
    }
}

/// A todo on a board: checkbox, title, the start of its notes, and its details as small labels.
struct TodoCard: View {
    let todo: TodoItem
    let projectTitle: String?
    let today: LocalDate
    var subtasks: (done: Int, total: Int)?
    var isSelected = false
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        let done = !todo.isOpen
        let facts = TodoFacts(todo: todo, projectTitle: projectTitle, today: today, subtasks: subtasks, marksToday: true)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TodoCheckbox(todo: todo)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    title.lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    if model.hasUnseenConflict(RecordPath(.todo, todo.recordID)) { ConflictBadge() }
                }
                let notes = todo.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !notes.isEmpty && !done {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                let labels = facts.labels
                if !labels.isEmpty || hasReminder {
                    FlowLayout(spacing: 8) {
                        ForEach(labels.indices, id: \.self) { labels[$0] }
                        if hasReminder { Image(systemName: "bell.fill") }
                    }
                    .labelStyle(CompactLabelStyle())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(facts.spoken(model)))
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BoardStyle.card(scheme), in: shape)
        .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0 : isHovered ? 0.12 : 0.05), radius: isHovered ? 4 : 1.5, y: 1)
        .opacity(done ? 0.75 : 1)
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(.snappy(duration: 0.25), value: done)
    }

    /// The priority marks run into the text, so long titles wrap below them.
    private var title: Text {
        let title = Text(todo.title.orUntitled()).strikethrough(!todo.isOpen).foregroundStyle(todo.isOpen ? .primary : .secondary)
        guard todo.priority != .none else { return title }
        return Text("\(Text(todo.priority.marks).foregroundStyle(todo.priority.color).fontWeight(.bold)) \(title)")
    }

    private var hasReminder: Bool { todo.hasReminders && todo.isOpen }

    private var border: Color {
        if isSelected { return model.appearance.accentColor }
        return Color.primary.opacity(isHovered ? 0.18 : 0.08)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: BoardStyle.corner) }
}
