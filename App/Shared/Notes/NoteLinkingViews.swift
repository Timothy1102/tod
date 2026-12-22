import NotebookCore
import NotebookData
import NotebookEditor
import SwiftData
import SwiftUI

/// Above a daily note: moving between days, and that day's todos (check them off here).
struct DailyNoteHeader: View {
    let day: LocalDate
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }, sort: \TodoItem.order) private var todos: [TodoItem]
    @AppStorage("dailyNoteTodosExpanded") private var expanded = true

    var body: some View {
        let today = LocalDate.today()
        let shown = dayTodos(today: today)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button("Previous Day", systemImage: "chevron.left") { model.openDailyNote(day.adding(days: -1), shell: shell) }
                Button("Next Day", systemImage: "chevron.right") { model.openDailyNote(day.adding(days: 1), shell: shell) }
                Text(dayName(today: today)).font(.subheadline.weight(.semibold)).padding(.leading, 4)
                if day != today {
                    Button("Today") { model.openDailyNote(today, shell: shell) }
                        .labelStyle(.titleOnly)
                        .font(.subheadline)
                }
                Spacer()
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Label(shown.isEmpty ? String(localized: "No todos") : String(localized: "\(shown.count) todo(s)"),
                          systemImage: expanded ? "chevron.down" : "chevron.right")
                        .font(.subheadline)
                }
                .disabled(shown.isEmpty)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            if expanded && !shown.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(shown.prefix(12)) { todo in row(todo, today: today) }
                    if shown.count > 12 {
                        Text("and \(shown.count - 12) more").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ todo: TodoItem, today: LocalDate) -> some View {
        HStack(spacing: 8) {
            Button {
                model.toggleDone(todo.recordID, undoManager: undoManager)
            } label: {
                Image(systemName: todo.isOpen ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(todo.isOpen ? Color.secondary : model.appearance.accentColor)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(todo.isOpen ? Text("Mark as done") : Text("Mark as not done"))
            Button {
                shell.open(.todo(todo.recordID))
            } label: {
                HStack(spacing: 6) {
                    Text(todo.title.orUntitled())
                        .foregroundStyle(todo.isOpen ? .primary : .secondary)
                        .strikethrough(!todo.isOpen)
                        .lineLimit(1)
                    if let deadline = todo.deadlineDate, deadline.day <= day, todo.isOpen {
                        Text(deadline.day < today ? "Overdue" : "Due")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(deadline.day < today ? .red : .orange)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.callout)
    }

    /// Today: what the Today list shows, plus what was completed today. Other days: todos planned or due
    /// that day, and those completed that day.
    private func dayTodos(today: LocalDate) -> [TodoItem] {
        let start = day.startOfDay(), end = day.adding(days: 1).startOfDay()
        func completedThatDay(_ t: TodoItem) -> Bool { t.completedAt.map { $0 >= start && $0 < end } ?? false }
        let list = todos.filter { t in
            if completedThatDay(t) { return true }
            guard t.isOpen else { return false }
            if day == today { return SmartList.today.includes(t, today: today) }
            return t.startDate?.day == day || t.deadlineDate?.day == day
        }
        return list.filter(\.isOpen) + list.filter { !$0.isOpen }
    }

    private func dayName(today: LocalDate) -> String {
        switch day {
        case today: String(localized: "Today")
        case today.adding(days: -1): String(localized: "Yesterday")
        case today.adding(days: 1): String(localized: "Tomorrow")
        default: day.startOfDay().formatted(.dateTime.weekday(.wide))
        }
    }
}

/// Above a template: what placeholders do, and whether daily notes start from it.
struct TemplateBanner: View {
    let noteID: String
    let kind: TemplateKind
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("New notes made from this template copy it, with {{date}}, {{time}} and {{weekday}} filled in (also in the title).")
            } icon: {
                Image(systemName: "doc.on.doc").foregroundStyle(.tint)
            }
            .font(.callout)
            Toggle("Use for daily notes", isOn: Binding(
                get: { kind == .daily },
                set: { on in model.perform { try model.store.setTemplate(noteID, on ? .daily : .note) } }
            ))
            .font(.callout)
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Notes to link to while typing `[[`: a list under the caret on the Mac (↑↓, Return, Esc), a bar above
/// the keyboard on iPhone.
struct LinkSuggestionsOverlay: View {
    @Environment(AppModel.self) private var model
    let editor: EditorController
    let pick: (LinkSuggestion) -> Void

    var body: some View {
        if editor.linkQuery != nil, !editor.linkSuggestions.isEmpty {
            #if os(macOS)
            GeometryReader { geo in
                let caret = editor.caretRect ?? CGRect(x: 20, y: 20, width: 1, height: 16)
                let width: CGFloat = 300
                let height = CGFloat(editor.linkSuggestions.count) * 26 + 10
                let below = caret.maxY + 4 + height <= geo.size.height
                list
                    .frame(width: width)
                    .offset(x: min(max(caret.minX - 10, 8), max(geo.size.width - width - 8, 8)),
                            y: below ? caret.maxY + 4 : max(caret.minY - height - 4, 0))
            }
            #else
            VStack {
                Spacer()
                bar
            }
            #endif
        }
    }

    private func label(_ s: LinkSuggestion) -> some View {
        Label {
            Text(s.noteID == nil ? String(localized: "New note “\(s.title)”") : s.title).lineLimit(1)
        } icon: {
            Image(systemName: s.noteID == nil ? "plus.circle" : "doc.text")
        }
    }

    #if os(macOS)
    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(editor.linkSuggestions.enumerated()), id: \.element.id) { i, s in
                Button { pick(s) } label: {
                    label(s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(i == editor.selectedSuggestion ? model.appearance.accentColor.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(i == editor.selectedSuggestion ? Color.white : Color.primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { editor.selectedSuggestion = i } }
            }
        }
        .padding(5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .shadow(radius: 8, y: 3)
    }
    #else
    private var bar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(editor.linkSuggestions) { s in
                    Button { pick(s) } label: {
                        label(s)
                            .font(.callout)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }
    #endif
}

/// Under a note: the notes that link to it.
struct BacklinksBar: View {
    let noteID: String
    let title: String
    @Environment(ShellState.self) private var shell
    @Query private var notes: [NoteItem]

    init(noteID: String, title: String) {
        self.noteID = noteID
        self.title = title
        _notes = Query(filter: NoteItem.mayLink(to: noteID), sort: \NoteItem.updated, order: .reverse)
    }

    var body: some View {
        let links = NoteItem.backlinks(to: noteID, title: title, in: notes)
        if !links.isEmpty {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    Label("Linked from", systemImage: "arrow.uturn.backward")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(links) { note in
                                Button {
                                    shell.open(.note(note.recordID))
                                } label: {
                                    Label(note.title.orUntitled(), systemImage: "doc.text")
                                        .font(.caption)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(.quaternary.opacity(0.6), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Linked from \(links.count) note(s)"))
        }
    }
}
