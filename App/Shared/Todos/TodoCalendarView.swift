import NotebookCore
import NotebookData
import SwiftUI
import UniformTypeIdentifiers

/// The calendar layout: a month or week of days with their todos and deadlines.
/// On iPhone a month strip over the todos of one day.
struct TodoCalendarView: View {
    let data: TodoScreenData

    var body: some View {
        #if os(macOS)
        MacCalendar(data: data)
        #else
        PhoneCalendar(data: data)
        #endif
    }
}

extension TodoScreenData {
    /// The todos on each day of a range, with the days repeating ones come back on.
    @MainActor
    func calendar(_ range: ClosedRange<LocalDate>, _ model: AppModel) -> TodoCalendar {
        let rules = Dictionary(todos.open.filter(\.repeats).compactMap { t in model.repeatRule(of: t).map { (t.recordID, $0) } },
                               uniquingKeysWith: { a, _ in a })
        return TodoCalendar(open: todos.open, completed: options.showsCompleted == true ? todos.completed.filter { $0.status == .done } : [],
                            rules: rules, in: range, today: today)
    }

    /// Todos in this list can be added on a day. An area without projects has nowhere to put them.
    var canAddToDays: Bool {
        if case .area = selection { !areaProjects.isEmpty } else { true }
    }
}

extension TodoViewOptions.CalendarSpan {
    var label: LocalizedStringKey {
        switch self {
        case .month: "Month"
        case .week: "Week"
        }
    }

    /// The weeks to show around a day.
    func weeks(around day: LocalDate) -> [[LocalDate]] {
        switch self {
        case .month: CalendarMonth(day).weeks()
        case .week: [day.week()]
        }
    }

    /// The same place in the next or previous month or week.
    func turn(_ day: LocalDate, by step: Int) -> LocalDate {
        switch self {
        case .month: CalendarMonth(day).adding(months: step).firstDay
        case .week: day.adding(days: 7 * step)
        }
    }

    /// "December 2026", or "21 – 27 Dec 2026".
    func title(_ day: LocalDate) -> String {
        switch self {
        case .month:
            return day.startOfDay().formatted(.dateTime.month(.wide).year())
        case .week:
            let week = day.week()
            return (week[0].startOfDay()..<week[6].startOfDay()).formatted(.interval.day().month(.abbreviated).year())
        }
    }
}

extension CalendarEntry {
    @MainActor
    func color(_ model: AppModel, today: LocalDate) -> Color {
        switch kind {
        case .repeated: .secondary
        case .deadline: todo.isOverdue(today: today) ? .red : .orange
        case .start: todo.priority == .none ? model.appearance.accentColor : todo.priority.color
        }
    }

    /// For VoiceOver, where a flag or a faint colour says nothing.
    var spoken: String {
        let title = todo.title.orUntitled()
        let text = switch kind {
        case .start: isDue ? String(localized: "\(title), due this day") : title
        case .deadline: String(localized: "Deadline: \(title)")
        case .repeated: String(localized: "\(title), repeats this day")
        }
        return todo.isOpen ? text : String(localized: "\(text), done")
    }
}

/// The todo or deadline being dragged in the calendar, and the day under it.
@MainActor
@Observable
final class CalendarDrag {
    enum Target: Hashable {
        case day(LocalDate)
        /// The tray: takes the date away.
        case undated
    }

    private(set) var id: String?
    private(set) var isDeadline = false
    private(set) var isActive = false
    private(set) var target: Target?
    @ObservationIgnored private var paging: Task<Void, Never>?

    @discardableResult
    func lift(_ id: String, deadline: Bool) -> NSItemProvider {
        end()
        self.id = id
        isDeadline = deadline
        return NSItemProvider(object: (deadline ? DragPayload.deadline(id) : DragPayload.todo(id)) as NSString)
    }

    func hover(_ new: Target) {
        isActive = true
        if target != new { target = new }
    }

    func leave(_ old: Target) {
        if target == old { target = nil }
    }

    func end() {
        paging?.cancel()
        id = nil
        isActive = false
        target = nil
    }

    /// Turns the page again and again while a todo is held over an arrow.
    func page(_ turn: (@MainActor () -> Void)?) {
        paging?.cancel()
        guard let turn else { return }
        paging = Task {
            while true {
                try? await Task.sleep(for: .milliseconds(650))
                if Task.isCancelled { return }
                turn()
            }
        }
    }

    func drop(_ model: AppModel, _ undoManager: UndoManager?) {
        if let id, let target {
            let day: LocalDate? = if case .day(let day) = target { day } else { nil }
            withAnimation(.snappy(duration: 0.25)) {
                if isDeadline {
                    model.moveDeadline(id, to: day, undoManager: undoManager)
                } else {
                    model.moveStart(id, to: day, undoManager: undoManager)
                }
            }
        }
        end()
    }
}

/// A day (or the tray) that takes a dragged todo or deadline.
struct CalendarDrop: DropDelegate {
    let target: CalendarDrag.Target
    let drag: CalendarDrag
    let model: AppModel
    let undoManager: UndoManager?

    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }
    func dropEntered(info: DropInfo) { drag.hover(target) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        drag.hover(target)
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { drag.leave(target) }
    func performDrop(info: DropInfo) -> Bool {
        guard drag.id != nil else { return false }
        drag.hover(target)
        drag.drop(model, undoManager)
        return true
    }
}

/// An arrow of the calendar: holding a todo over it turns the page.
struct PageDrop: DropDelegate {
    let drag: CalendarDrag
    let turn: @MainActor () -> Void

    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }
    func dropEntered(info: DropInfo) { drag.page(turn) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .cancel) }
    func dropExited(info: DropInfo) { drag.page(nil) }
    func performDrop(info: DropInfo) -> Bool {
        drag.end()
        return false
    }
}

extension View {
    /// Lets a row or chip be dragged to another day. What moves along is small, so the days stay in view.
    func dragsInCalendar(_ todo: TodoItem, deadline: Bool, _ drag: CalendarDrag) -> some View {
        onDrag { drag.lift(todo.recordID, deadline: deadline) } preview: { DragLabel(title: todo.title.orUntitled(), deadline: deadline) }
            .onDragSessionUpdated { session in
                switch session.phase {
                // iOS may reuse what an earlier drag provided, without asking `onDrag` again.
                case .initial, .active:
                    if drag.id != todo.recordID || drag.isDeadline != deadline { drag.lift(todo.recordID, deadline: deadline) }
                case .ended: drag.end()
                default: break
                }
            }
    }
}

private struct DragLabel: View {
    let title: String
    let deadline: Bool

    var body: some View {
        Label(title, systemImage: deadline ? "flag.fill" : "circle")
            .labelStyle(CompactLabelStyle())
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: 200)
            .fixedSize()
            .contentShape(.dragPreview, Capsule())
    }
}
