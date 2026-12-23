import NotebookCore
import NotebookData
import SwiftUI

/// Everything a todo holds, to read and copy but not to change: an earlier version, or one in Recently Deleted.
struct TodoReadout: View {
    let todo: Todo
    var subtasks: [TodoItem] = []
    @Environment(AppModel.self) private var model

    var body: some View {
        Text(todo.title.orUntitled()).font(.title2.bold()).textSelection(.enabled)
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
            field("Status", Text(todo.status.label))
            field("Priority", Text(todo.priority.label))
            if let start = todo.start { field("When", Text(start.displayText)) }
            if let deadline = todo.deadline { field("Deadline", Text(deadline.displayText)) }
            if todo.someday { field("Someday", Text("Yes")) }
            if let rule = todo.repeats { field("Repeat", Text(rule.displayText)) }
            if let project { field("Project", Text(project)) }
            if !todo.tags.isEmpty { field("Tags", Text(todo.tags.map { "#\($0)" }.joined(separator: " "))) }
            if !todo.reminders.isEmpty { field("Reminders", Text(todo.reminders.map(\.label).joined(separator: "\n"))) }
        }
        .font(.callout)
        let notes = todo.notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            Text(notes).textSelection(.enabled)
            LinksInText(text: notes)
        }
        PictureThumbnails(sources: todo.notes.sources)
        if !subtasks.isEmpty {
            Text("Subtasks").font(.headline)
            ForEach(subtasks) { sub in
                Label {
                    Text(sub.title.orUntitled()).strikethrough(!sub.isOpen).textSelection(.enabled)
                } icon: {
                    Image(systemName: sub.isOpen ? "circle" : "checkmark.circle.fill")
                        .accessibilityLabel(sub.isOpen ? Text("Not done") : Text("Done"))
                }
                .foregroundStyle(sub.isOpen ? .primary : .secondary)
            }
        }
        if !todo.comments.isEmpty {
            Text("Comments").font(.headline)
            ForEach(todo.comments) { comment in
                VStack(alignment: .leading, spacing: 2) {
                    let content = comment.content
                    if !content.text.isEmpty { Text(content.text).textSelection(.enabled) }
                    PictureThumbnails(sources: content.sources)
                    Text(comment.created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Its name, also if it was deleted too.
    private var project: String? {
        guard let id = todo.project, let project = try? model.store.record(Project.self, id: id) else { return nil }
        return project.title.orUntitled(String(localized: "Untitled Project"))
    }

    private func field(_ label: LocalizedStringKey, _ value: Text) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            value
        }
    }
}
