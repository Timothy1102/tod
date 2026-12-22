import NotebookCore
import NotebookData
import SwiftUI

/// The calendar on iPhone: a month (or one week) with a dot per todo, over the todos of the chosen day.
/// A todo can be dragged from the list onto a day; its menu does the same.
struct PhoneCalendar: View {
    let data: TodoScreenData
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag = CalendarDrag()
    @State private var day = LocalDate.today()
    @State private var forward = true
    @State private var showsUndated = false

    private var span: TodoViewOptions.CalendarSpan { data.options.span }

    var body: some View {
        let weeks = span.weeks(around: day)
        let calendar = data.calendar(weeks[0][0]...weeks[weeks.count - 1][6], model)
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                header
                weekdays(weeks[0])
                ZStack(alignment: .top) {
                    grid(weeks, calendar)
                        .id(span == .month ? CalendarMonth(day).firstDay : weeks[0][0])
                        .transition(reduceMotion ? .opacity : .push(from: forward ? .trailing : .leading))
                }
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                    let x = value.translation.width
                    if abs(x) > 50, abs(x) > abs(value.translation.height) * 1.5 { turn(x < 0 ? 1 : -1) }
                })
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            Divider()
            dayList(calendar)
        }
    }

    // MARK: Moving about

    private func turn(_ step: Int) {
        let next = span.turn(day, by: step)
        // Back in this month, today is what you want to see.
        choose(span == .month && CalendarMonth(next).contains(data.today) ? data.today : next)
    }

    private func choose(_ new: LocalDate) {
        forward = new > day
        withAnimation(.snappy(duration: 0.25)) { day = new }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { model.views[data.selection].span = span == .month ? .week : .month }
            } label: {
                HStack(spacing: 5) {
                    if case .day(let target) = drag.target {
                        // The finger covers the day under it.
                        Text(target.startOfDay(), format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline).foregroundStyle(.tint)
                    } else {
                        Text(day.startOfDay(), format: .dateTime.month(.wide).year()).font(.headline).foregroundStyle(.primary)
                        Image(systemName: "chevron.up").font(.caption.weight(.bold)).rotationEffect(.degrees(span == .month ? 0 : 180))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(span == .month ? Text("Shows one week") : Text("Shows the whole month"))
            Spacer()
            if day != data.today {
                Button("Today") { choose(data.today) }.font(.subheadline)
            }
            arrow("Previous", "chevron.left", -1)
            arrow("Next", "chevron.right", 1)
        }
        .padding(.leading, 8)
        .frame(minHeight: 40)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func arrow(_ title: LocalizedStringKey, _ symbol: String, _ step: Int) -> some View {
        Button { turn(step) } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .onDrop(of: [.plainText], delegate: PageDrop(drag: drag) { turn(step) })
    }

    // MARK: Grid

    private func weekdays(_ week: [LocalDate]) -> some View {
        HStack(spacing: 0) {
            ForEach(week, id: \.self) { day in
                Text(day.startOfDay(), format: .dateTime.weekday(.narrow))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        // Seven columns can't grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
    }

    private func grid(_ weeks: [[LocalDate]], _ calendar: TodoCalendar) -> some View {
        let month = CalendarMonth(day)
        return VStack(spacing: 2) {
            ForEach(weeks, id: \.first) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { d in
                        PhoneDayCell(day: d, entries: calendar[d], isChosen: d == day, isDimmed: span == .month && !month.contains(d),
                                     today: data.today, drag: drag) { choose(d) }
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: The chosen day

    private func dayList(_ calendar: TodoCalendar) -> some View {
        let entries = calendar[day]
        return CardList {
            Section(day.startOfDay().formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                if data.canAddToDays, data.areaProjects.isEmpty {
                    NewTodoField(context: data.selection) { todo in
                        data.fitQuickFilters(&todo)
                        if todo.start == nil {
                            todo.start = PlanDate(day)
                            todo.someday = false
                        }
                    }
                    // A new field per day, so half a title doesn't move along.
                    .id(day)
                }
                ForEach(entries.filter { $0.kind == .start }) { row($0.todo, deadline: false, on: day) }
                if entries.isEmpty {
                    Text("Nothing on this day").foregroundStyle(.secondary)
                }
            }
            let deadlines = entries.filter { $0.kind == .deadline }
            if !deadlines.isEmpty {
                Section("Deadline") {
                    ForEach(deadlines) { row($0.todo, deadline: true, on: day) }
                }
            }
            let repeats = entries.filter { $0.kind == .repeated }
            if !repeats.isEmpty {
                Section("Repeats") {
                    ForEach(repeats) { entry in
                        ItemLink(item: .todo(entry.todo.recordID)) {
                            Label(entry.todo.title.orUntitled(), systemImage: "repeat").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !calendar.undated.isEmpty {
                Section {
                    if showsUndated {
                        ForEach(calendar.undated) { row($0, deadline: false) }
                    }
                } header: {
                    Button {
                        withAnimation { showsUndated.toggle() }
                    } label: {
                        Label("No Date (\(calendar.undated.count))", systemImage: showsUndated ? "chevron.down" : "chevron.right")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: entries.map(\.id))
    }

    /// `day` is the one in the header, which the row doesn't repeat.
    private func row(_ todo: TodoItem, deadline: Bool, on day: LocalDate? = nil) -> some View {
        TodoLinkRow(todo: todo, projectTitle: data.projectTitle(todo), today: data.today, subtasks: data.subtasks[todo.recordID],
                    implied: .init(day: day))
            .dragsInCalendar(todo, deadline: deadline, drag)
    }
}

/// A day of the month: its number and up to three dots.
private struct PhoneDayCell: View {
    let day: LocalDate
    let entries: [CalendarEntry]
    let isChosen: Bool
    let isDimmed: Bool
    let today: LocalDate
    let drag: CalendarDrag
    let choose: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let accent = model.appearance.accentColor
        let isTarget = drag.target == .day(day)
        VStack(spacing: 3) {
            Text(day.day, format: .number)
                .font(.body.weight(day == today || isChosen ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isChosen ? AnyShapeStyle(.white) : day == today ? AnyShapeStyle(accent) : isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .frame(width: 32, height: 32)
                .background { if isChosen { Circle().fill(accent) } else if isTarget { Circle().fill(accent.opacity(0.25)) } }
            HStack(spacing: 3) {
                ForEach(entries.prefix(3)) { entry in
                    let color = entry.color(model, today: today)
                    switch entry.kind {
                    case .start: Circle().fill(color.opacity(entry.todo.isOpen ? 1 : 0.35)).frame(width: 5, height: 5)
                    case .deadline: Image(systemName: "flag.fill").font(.system(size: 6)).foregroundStyle(color)
                    case .repeated: Circle().strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1).frame(width: 5, height: 5)
                    }
                }
            }
            .frame(height: 6)
            .opacity(isDimmed ? 0.5 : 1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 1)
        .background { if isTarget { RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.12)) } }
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .onDrop(of: [.plainText], delegate: CalendarDrop(target: .day(day), drag: drag, model: model, undoManager: undoManager))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.startOfDay(), format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text(entries.isEmpty ? "No todos" : "^[\(entries.count) todo](inflect: true)"))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, choose)
    }
}
