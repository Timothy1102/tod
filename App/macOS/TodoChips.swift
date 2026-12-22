import NotebookCore
import NotebookData
import SwiftUI

/// A todo's dates, reminders, status, priority, project and tags as a wrapping row of chips. A chip shows its
/// value, or only its name while it has none, and opens a menu or a popover to change it.
struct TodoChips: View {
    let todo: TodoItem
    let projects: [ProjectItem]
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @State private var editing: Editing?

    private enum Editing { case when, deadline, repeating, reminders, tags }

    private var id: String { todo.recordID }

    var body: some View {
        FlowLayout(spacing: 6) {
            chip(todo.someday ? SmartList.someday.titleText : todo.startDate?.displayText, "When", "calendar", .when) {
                PlanDatePopover(value: todo.startDate, someday: todo.someday) { new in
                    model.update(Todo.self, id: id) { $0.start = new; $0.someday = false }
                } onSomeday: {
                    model.schedule([id], .someday, undoManager: undoManager)
                }
            }
            chip(todo.deadlineDate.map { String(localized: "Due \($0.displayText)") }, "Deadline", "flag", .deadline,
                 color: todo.isOverdue(today: .today()) ? .red : .primary) {
                PlanDatePopover(value: todo.deadlineDate) { new in model.update(Todo.self, id: id) { $0.deadline = new } }
            }
            if todo.parentID == nil {
                chip(model.repeatRule(of: todo)?.displayText, "Repeat", "repeat", .repeating) {
                    form { RepeatSection(todoID: id) }
                }
            }
            chip(todo.hasReminders ? String(localized: "Reminders") : nil, "Remind", todo.hasReminders ? "bell.fill" : "bell", .reminders) {
                form { RemindersSection(todoID: id) }
            }
            menu(todo.status == .todo ? nil : Text(todo.status.label), "Status", todo.status.symbol) {
                StatusMenuItems(current: todo.status) { model.setStatus(id, $0, undoManager: undoManager) }
            }
            menu(todo.priority == .none ? nil : Text(verbatim: todo.priority.title), "Priority", "exclamationmark",
                 color: todo.priority == .none ? .primary : todo.priority.color) {
                Picker("Priority", selection: Binding(get: { todo.priority }, set: { p in model.update(Todo.self, id: id) { $0.priority = p } })) {
                    ForEach(Priority.allCases.reversed(), id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
            menu(project.map { Text(verbatim: $0) }, "Project", "folder") {
                Picker("Project", selection: Binding(get: { todo.projectID }, set: { p in model.update(Todo.self, id: id) { $0.project = p } })) {
                    Text("None").tag(String?.none)
                    ForEach(projects) { Text($0.displayTitle).tag(Optional($0.recordID)) }
                }
                .pickerStyle(.inline)
            }
            chip(todo.tagNames.isEmpty ? nil : todo.tagNames.map { "#\($0)" }.joined(separator: " "), "Tags", "tag", .tags) {
                form {
                    TagsField(tags: todo.tagNames, suggestions: model.stats.tags.map(\.name)) { new in
                        model.update(Todo.self, id: id) { $0.tags = new }
                    }
                }
            }
        }
        .padding(.vertical, 2)
        // "Pick a Date…" in the Todo menu.
        .onChange(of: shell.scheduling, initial: true) { _, new in
            guard new?.anchor == id, shell.openItem == .todo(id) else { return }
            shell.scheduling = nil
            editing = .when
        }
    }

    private var project: String? {
        projects.first { $0.recordID == todo.projectID }?.title.orUntitled(String(localized: "Untitled Project"))
    }

    // MARK: Chips

    private func chip(_ value: String?, _ name: LocalizedStringKey, _ symbol: String, _ kind: Editing, color: Color = .primary,
                      @ViewBuilder popover: @escaping () -> some View) -> some View {
        Button { editing = kind } label: {
            ChipLabel(value: value.map { Text(verbatim: $0) }, name: name, symbol: symbol, color: color)
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(get: { editing == kind }, set: { if !$0, editing == kind { editing = nil } }), arrowEdge: .bottom, content: popover)
    }

    private func menu(_ value: Text?, _ name: LocalizedStringKey, _ symbol: String, color: Color = .primary,
                      @ViewBuilder items: @escaping () -> some View) -> some View {
        Menu(content: items) {
            ChipLabel(value: value, name: name, symbol: symbol, color: color)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content)
            .formStyle(.grouped)
            // The details around the chips hide them.
            .labelsVisibility(.visible)
            .frame(width: 340)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChipLabel: View {
    let value: Text?
    let name: LocalizedStringKey
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small)
            (value ?? Text(name)).lineLimit(1)
        }
        .font(.callout)
        .foregroundStyle(value == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.tint.opacity(value == nil ? 0.06 : 0.14), in: Capsule())
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(value ?? Text("None"))
    }
}

/// A date in a popover: the usual days, a month to pick any other, and an optional time.
struct PlanDatePopover: View {
    let value: PlanDate?
    /// Whether it is put off to Someday; nil where that makes no sense (a deadline).
    var someday: Bool?
    let onChange: (PlanDate?) -> Void
    var onSomeday: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                day("Today", .today)
                day("Tomorrow", .tomorrow)
                day("This Weekend", .weekend)
                day("Next Week", .nextWeek)
                if someday != nil {
                    Button("Someday") { onSomeday(); dismiss() }
                }
                if value != nil || someday == true {
                    Divider()
                    Button("Clear") { onChange(nil); dismiss() }
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
            VStack(alignment: .leading, spacing: 10) {
                DatePicker("Date", selection: Binding(
                    get: { (value?.day ?? .today()).startOfDay() },
                    set: { onChange(PlanDate(LocalDate($0), time: value?.time)) }
                ), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .focusEffectDisabled()
                HStack {
                    Toggle("Time", isOn: Binding(
                        get: { value?.time != nil },
                        set: { on in onChange(PlanDate(value?.day ?? .today(), time: on ? AppConfig.defaultReminderTime : nil)) }
                    ))
                    .toggleStyle(.checkbox)
                    if let value, let time = value.time {
                        DatePicker("Time", selection: Binding(
                            get: { PlanDate(value.day, time: time).instant() },
                            set: { onChange(PlanDate(instant: $0).withDay(value.day)) }
                        ), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                }
                .frame(minHeight: 24)
            }
            .fixedSize()
        }
        .labelsVisibility(.visible)
        .padding(14)
    }

    private func day(_ title: LocalizedStringKey, _ choice: ScheduleChoice) -> some View {
        Button(title) {
            if case .day(let day) = choice { onChange(PlanDate(day, time: value?.time)) }
            dismiss()
        }
    }
}
