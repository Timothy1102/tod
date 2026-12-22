import NotebookCore
import NotebookData
import SwiftUI

/// The calendar on the Mac: a month grid or seven tall days, with a tray of todos without a date beside it.
struct MacCalendar: View {
    let data: TodoScreenData
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var drag = CalendarDrag()
    /// A day in the month or week being shown.
    @State private var anchor = LocalDate.today()
    /// The day whose todos are listed in full.
    @State private var openDay: LocalDate?
    @State private var gridHeight: CGFloat = 0
    @State private var width: CGFloat = 0
    /// Which way the last page turn went.
    @State private var forward = true
    @FocusState private var isFocused: Bool

    private var span: TodoViewOptions.CalendarSpan { data.options.span }
    /// The tray makes way for an open note when the days would get too narrow to read.
    private var hasRoomForTray: Bool { shell.detail == nil || width >= 760 }
    /// Until you choose, it is there when the days stay wide enough for a few words.
    private var showsTray: Bool { data.options.showsUndated ?? (width >= 1050) }

    var body: some View {
        let weeks = span.weeks(around: anchor)
        let calendar = data.calendar(weeks[0][0]...weeks[weeks.count - 1][6], model)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header(undated: calendar.undated.count)
                weekdays(weeks[0])
                Divider()
                ZStack {
                    if span == .month {
                        month(weeks, calendar)
                            .id(CalendarMonth(anchor))
                            .transition(.push(from: forward ? .bottom : .top))
                    } else {
                        week(weeks[0], calendar)
                            .id(weeks[0][0])
                            .transition(.push(from: forward ? .trailing : .leading))
                    }
                }
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { gridHeight = $0 }
            }
            if showsTray && hasRoomForTray {
                Divider()
                UndatedTray(todos: calendar.undated, data: data, drag: drag)
                    .frame(width: 240)
                    .transition(.move(edge: .trailing))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard !NSApp.isTyping else { return .ignored }
            turn(press.key == .leftArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(.escape) {
            guard shell.detail != nil else { return .ignored }
            shell.detail = nil
            return .handled
        }
        .onChange(of: openDay) {
            guard openDay == nil else { return }
            // The arrows turn the page again once the day has closed.
            Task { if !NSApp.isTyping { isFocused = true } }
        }
        .onChange(of: shell.focusNewTodo) {
            guard data.canAddToDays else { return }
            goToToday()
            openDay = data.today
        }
    }

    private func turn(_ step: Int) {
        forward = step > 0
        withAnimation(.snappy(duration: 0.25)) { anchor = span.turn(anchor, by: step) }
    }

    private func goToToday() {
        guard !span.weeks(around: anchor).joined().contains(data.today) || CalendarMonth(anchor) != CalendarMonth(data.today) else { return }
        forward = data.today > anchor
        withAnimation(.snappy(duration: 0.25)) { anchor = data.today }
    }

    // MARK: Header

    private func header(undated: Int) -> some View {
        HStack(spacing: 10) {
            Text(span.title(anchor))
                .font(.title2.bold())
                .contentTransition(.numericText())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                arrow("Previous", "chevron.left", -1)
                Button("Today") { goToToday() }.fixedSize()
                arrow("Next", "chevron.right", 1)
            }
            Picker("Show", selection: model.views.binding(data.selection).span) {
                ForEach(TodoViewOptions.CalendarSpan.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if hasRoomForTray {
                Toggle(isOn: Binding(get: { showsTray }, set: { on in
                    withAnimation(.snappy(duration: 0.25)) { model.views[data.selection].showsUndated = on }
                })) {
                    Label("No Date", systemImage: "tray").labelStyle(.iconOnly)
                }
                .toggleStyle(.button)
                .help(undated == 0 ? "Todos without a date" : "^[\(undated) todo](inflect: true) without a date")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func arrow(_ title: LocalizedStringKey, _ symbol: String, _ step: Int) -> some View {
        Button(title, systemImage: symbol) { turn(step) }
            .labelStyle(.iconOnly)
            .onDrop(of: [.plainText], delegate: PageDrop(drag: drag) { turn(step) })
    }

    private func weekdays(_ week: [LocalDate]) -> some View {
        HStack(spacing: 0) {
            ForEach(week, id: \.self) { day in
                HStack(spacing: 6) {
                    Text(day.startOfDay(), format: .dateTime.weekday(.abbreviated)).foregroundStyle(.secondary)
                    if span == .week { DayNumber(day: day, today: data.today, isDimmed: false) }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: span == .week ? .center : .leading)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
        .accessibilityHidden(span == .month)
    }

    // MARK: Month

    private func month(_ weeks: [[LocalDate]], _ calendar: TodoCalendar) -> some View {
        let height = gridHeight / CGFloat(weeks.count)
        let fits = max(Int((height - 30) / 22), 0)
        let month = CalendarMonth(anchor)
        return VStack(spacing: 0) {
            ForEach(weeks, id: \.first) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { day in
                        MonthCell(day: day, entries: calendar[day], fits: fits, isDimmed: !month.contains(day), data: data, drag: drag, openDay: $openDay)
                            .overlay(alignment: .leading) { if day != week.first { DayLine() } }
                    }
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .top) { if week != weeks.first { Divider() } }
            }
        }
    }

    // MARK: Week

    private func week(_ days: [LocalDate], _ calendar: TodoCalendar) -> some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                WeekColumn(day: day, entries: calendar[day], data: data, drag: drag, openDay: $openDay)
                    .overlay(alignment: .leading) { if day != days.first { DayLine() } }
            }
        }
    }
}

/// The line between two days.
private struct DayLine: View {
    var body: some View {
        Rectangle().fill(.separator).frame(width: 1).allowsHitTesting(false)
    }
}

/// The number of a day; today's is in a filled circle.
private struct DayNumber: View {
    let day: LocalDate
    let today: LocalDate
    let isDimmed: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // The first of a month names it, where two months meet.
        let isFirst = day.day == 1 && isDimmed
        Text(day.startOfDay(), format: isFirst ? .dateTime.day().month(.abbreviated) : .dateTime.day())
            .font(.callout.weight(day == today ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(day == today ? AnyShapeStyle(.white) : isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 5)
            .frame(minWidth: 22, minHeight: 22)
            .background { if day == today { Capsule().fill(model.appearance.accentColor) } }
    }
}

private struct MonthCell: View {
    let day: LocalDate
    let entries: [CalendarEntry]
    /// Lines for todos in the cell's height.
    let fits: Int
    let isDimmed: Bool
    let data: TodoScreenData
    let drag: CalendarDrag
    @Binding var openDay: LocalDate?
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var isHovered = false

    var body: some View {
        let isTarget = drag.target == .day(day)
        let shown = entries.count > fits ? Array(entries.prefix(max(fits - 1, 0))) : entries
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                DayNumber(day: day, today: data.today, isDimmed: isDimmed)
                Spacer()
                if isHovered && !drag.isActive && data.canAddToDays {
                    Button("Add Todo", systemImage: "plus") { openDay = day }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Add a todo on this day")
                }
            }
            .frame(height: 24)
            ForEach(shown) { CalendarChip(entry: $0, data: data, drag: drag) }
            if entries.count > shown.count {
                Button("\(entries.count - shown.count) more") { openDay = day }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 5)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .opacity(isDimmed ? 0.6 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTarget ? model.appearance.accentColor.opacity(0.14) : .clear)
        .contentShape(Rectangle())
        .clipped()
        .onTapGesture(count: 2) { if data.canAddToDays { openDay = day } }
        .onHover { isHovered = $0 }
        .onDrop(of: [.plainText], delegate: CalendarDrop(target: .day(day), drag: drag, model: model, undoManager: undoManager))
        .popover(isPresented: Binding(get: { openDay == day }, set: { if !$0 && openDay == day { openDay = nil } }), arrowEdge: .trailing) {
            DayPopover(day: day, entries: entries, data: data, drag: drag) { openDay = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(day.startOfDay().formatted(.dateTime.weekday(.wide).day().month(.wide))), ^[\(entries.count) todo](inflect: true)"))
        .accessibilityAction(named: Text("Add Todo")) { openDay = day }
    }
}

/// All todos of one day, and a field to add one.
private struct DayPopover: View {
    let day: LocalDate
    let entries: [CalendarEntry]
    let data: TodoScreenData
    let drag: CalendarDrag
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(day.startOfDay(), format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline)
            if !entries.isEmpty {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(entries) { CalendarChip(entry: $0, data: data, drag: drag, isTall: true) }
                    }
                }
                .frame(maxHeight: 280)
                .fixedSize(horizontal: false, vertical: true)
            }
            if data.canAddToDays {
                InlineComposer(data: data, place: { if $0.start == nil { $0.start = PlanDate(day); $0.someday = false } }, close: close)
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}

private struct WeekColumn: View {
    let day: LocalDate
    let entries: [CalendarEntry]
    let data: TodoScreenData
    let drag: CalendarDrag
    /// The day with its "New todo" field open.
    @Binding var openDay: LocalDate?
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(entries) { CalendarChip(entry: $0, data: data, drag: drag, isTall: true) }
                if data.canAddToDays {
                    if openDay == day {
                        InlineComposer(data: data, place: { if $0.start == nil { $0.start = PlanDate(day); $0.someday = false } }) { if openDay == day { openDay = nil } }
                    } else {
                        Button { openDay = day } label: {
                            Image(systemName: "plus")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel(Text("Add Todo"))
                    }
                }
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(drag.target == .day(day) ? model.appearance.accentColor.opacity(0.14)
                    : day == data.today ? model.appearance.accentColor.opacity(0.04) : .clear)
        .contentShape(Rectangle())
        .onDrop(of: [.plainText], delegate: CalendarDrop(target: .day(day), drag: drag, model: model, undoManager: undoManager))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(day.startOfDay(), format: .dateTime.weekday(.wide).day().month(.wide)))
    }
}

/// A todo or deadline in a day: one line in a month, several in a week.
struct CalendarChip: View {
    let entry: CalendarEntry
    let data: TodoScreenData
    let drag: CalendarDrag
    var isTall = false
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        let id = entry.todo.recordID
        if entry.kind == .repeated {
            // Not there yet, so it can't be moved. A click opens the todo it will come from.
            content.onTapGesture { shell.open(.todo(id)) }
        } else {
            content
                .onTapGesture { shell.open(.todo(id)) }
                .contentShape(.dragPreview, shape)
                // A todo with a start and a deadline is there twice.
                .todoMenu(entry.todo, showsPopover: entry.kind == .start || entry.todo.start == nil)
                .dragsInCalendar(entry.todo, deadline: entry.kind == .deadline, drag)
                .opacity(isDragged ? 0.35 : 1)
        }
    }

    private var isDragged: Bool {
        drag.isActive && drag.id == entry.todo.recordID && drag.isDeadline == (entry.kind == .deadline)
    }

    private var content: some View {
        let todo = entry.todo, color = entry.color(model, today: data.today), done = !todo.isOpen
        let isSelected = shell.openItem == .todo(todo.recordID) && entry.kind != .repeated
        let symbol = Group {
            switch entry.kind {
            case .start: TodoCheckbox(todo: todo, font: .caption)
            case .deadline: Image(systemName: "flag.fill").font(.caption2).foregroundStyle(color)
            case .repeated: Image(systemName: "repeat").font(.caption2)
            }
        }
        let title = Text(todo.title.orUntitled())
            .strikethrough(done)
            .foregroundStyle(done || entry.kind == .repeated ? .secondary : .primary)
        let due = Image(systemName: "flag.fill").font(.caption2).foregroundStyle(todo.isOverdue(today: data.today) ? .red : .orange)
        let time = entry.time.map { time in
            Text(PlanDate(entry.day, time: time).instant(), format: .dateTime.hour().minute())
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        return Group {
            if isTall {
                // The columns of a week are narrow: the title has their whole width, below the checkbox and the time.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        symbol
                        time
                        Spacer(minLength: 0)
                        if entry.isDue { due }
                    }
                    WholeWords(text: todo.title.orUntitled(), lines: 3) { title }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    symbol
                    title.lineLimit(1)
                    Spacer(minLength: 0)
                    if entry.isDue { due }
                    time
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 5)
        .padding(.vertical, isTall ? 5 : 2)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .background(entry.kind == .repeated ? .clear : color.opacity(done ? 0.06 : 0.13), in: shape)
        .overlay {
            if isSelected {
                shape.strokeBorder(model.appearance.accentColor, lineWidth: 1.5)
            } else if entry.kind == .repeated {
                shape.strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .contentShape(shape)
        .help(entry.spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(entry.spoken))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { shell.open(.todo(todo.recordID)) }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 5) }
}

/// Text of a few lines that is never broken inside a word: with one that is too long for a line, it is cut off
/// at the end of the first line instead.
private struct WholeWords<Content: View>: View {
    let text: String
    let lines: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        FitsWords {
            content().lineLimit(lines).multilineTextAlignment(.leading)
            content().lineLimit(1)
            // As wide as the longest word, to compare with the room there is.
            ForEach(Array(Set(text.split(whereSeparator: \.isWhitespace).sorted { $0.count > $1.count }.prefix(3))), id: \.self) {
                Text($0).lineLimit(1).fixedSize().hidden().accessibilityHidden(true)
            }
        }
    }

    /// Shows its first view if all of the words after the second fit the width, else the second.
    private struct FitsWords: Layout {
        private func choice(_ subviews: Subviews, _ width: CGFloat) -> Int {
            subviews.dropFirst(2).allSatisfy { $0.sizeThatFits(.unspecified).width <= width } ? 0 : 1
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews[choice(subviews, proposal.width ?? .infinity)].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let shown = choice(subviews, bounds.width)
            for (i, view) in subviews.enumerated() {
                let place = i == shown ? bounds.origin : CGPoint(x: bounds.minX, y: -100_000)
                view.place(at: place, proposal: ProposedViewSize(width: bounds.width, height: nil))
            }
        }
    }
}

/// Todos without a date: drag one onto a day to plan it, or drop one here to take its date away.
private struct UndatedTray: View {
    let todos: [TodoItem]
    let data: TodoScreenData
    let drag: CalendarDrag
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let isTarget = drag.target == .undated
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("No Date").fontWeight(.semibold)
                Text(todos.count, format: .number).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(spacing: BoardStyle.gap) {
                    ForEach(todos) { card($0) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .overlay {
                if todos.isEmpty {
                    Text("Drop a todo here to take its date away.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(isTarget ? model.appearance.accentColor.opacity(0.14) : Color.primary.opacity(0.025))
        .contentShape(Rectangle())
        .onDrop(of: [.plainText], delegate: CalendarDrop(target: .undated, drag: drag, model: model, undoManager: undoManager))
    }

    private func card(_ todo: TodoItem) -> some View {
        let id = todo.recordID
        return TodoCard(todo: todo, projectTitle: data.projectTitle(todo), today: data.today, subtasks: data.subtasks[id],
                        isSelected: shell.openItem == .todo(id))
            .font(.callout)
            .onTapGesture { shell.open(.todo(id)) }
            .contentShape(.dragPreview, RoundedRectangle(cornerRadius: BoardStyle.corner))
            .todoMenu(todo)
            .dragsInCalendar(todo, deadline: false, drag)
            .opacity(drag.isActive && drag.id == id ? 0.35 : 1)
    }
}
