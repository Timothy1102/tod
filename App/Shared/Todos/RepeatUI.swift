import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

extension Weekday {
    /// "Mon", in the user's language.
    var shortName: String { Calendar.current.shortWeekdaySymbols[calendarNumber - 1] }
    var fullName: String { Calendar.current.weekdaySymbols[calendarNumber - 1] }

    /// The week starting on the user's first day.
    static var inLocalOrder: [Weekday] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { Weekday(calendarNumber: (first - 1 + $0) % 7 + 1) }
    }
}

extension Recurrence {
    /// "Every day", "Every 2 weeks on Mon, Thu", "Every month on day 31", "Every year on 24 Dec", "3 days after completion".
    var displayText: String {
        if afterCompletion { return String(localized: "\(spanText) after completion") }
        switch unit {
        case .day:
            return everyText
        case .week:
            if weekdays == Weekday.weekdays && interval == 1 { return String(localized: "Every weekday") }
            if weekdays.isEmpty || weekdays.count == 7 { return weekdays.isEmpty ? everyText : String(localized: "\(everyText) on every day") }
            let days = Weekday.inLocalOrder.filter(weekdays.contains).map(\.shortName).joined(separator: ", ")
            return String(localized: "\(everyText) on \(days)")
        case .month:
            guard let day else { return everyText }
            return String(localized: "\(everyText) on day \(day)")
        case .year:
            guard let day, let month else { return everyText }
            // A leap year, so 29 February has a date to show.
            let date = LocalDate(year: 2028, month: month, day: day).startOfDay()
            return String(localized: "\(everyText) on \(date.formatted(.dateTime.day().month(.abbreviated)))")
        }
    }

    private var everyText: String {
        if interval == 1 {
            return switch unit {
            case .day: String(localized: "Every day")
            case .week: String(localized: "Every week")
            case .month: String(localized: "Every month")
            case .year: String(localized: "Every year")
            }
        }
        return switch unit {
        case .day: String(localized: "Every \(interval) days")
        case .week: String(localized: "Every \(interval) weeks")
        case .month: String(localized: "Every \(interval) months")
        case .year: String(localized: "Every \(interval) years")
        }
    }

    private var spanText: String {
        if interval == 1 {
            return switch unit {
            case .day: String(localized: "1 day")
            case .week: String(localized: "1 week")
            case .month: String(localized: "1 month")
            case .year: String(localized: "1 year")
            }
        }
        return switch unit {
        case .day: String(localized: "\(interval) days")
        case .week: String(localized: "\(interval) weeks")
        case .month: String(localized: "\(interval) months")
        case .year: String(localized: "\(interval) years")
        }
    }
}

extension Recurrence.Unit {
    /// The unit after "Every" and a number.
    func label(_ interval: Int) -> String {
        switch self {
        case .day: interval == 1 ? String(localized: "Day") : String(localized: "Days")
        case .week: interval == 1 ? String(localized: "Week") : String(localized: "Weeks")
        case .month: interval == 1 ? String(localized: "Month") : String(localized: "Months")
        case .year: interval == 1 ? String(localized: "Year") : String(localized: "Years")
        }
    }
}

/// The common rules, as offered in menus.
enum RepeatPreset: CaseIterable, Identifiable {
    case daily, weekdays, weekly, monthly, yearly
    var id: Self { self }

    var label: LocalizedStringKey {
        switch self {
        case .daily: "Every Day"
        case .weekdays: "Every Weekday"
        case .weekly: "Every Week"
        case .monthly: "Every Month"
        case .yearly: "Every Year"
        }
    }

    /// The days come from the todo's date when the rule is set (`Todo.setRepeat`).
    var rule: Recurrence {
        switch self {
        case .daily: Recurrence(.day)
        case .weekdays: Recurrence(.week, on: Weekday.weekdays)
        case .weekly: Recurrence(.week)
        case .monthly: Recurrence(.month)
        case .yearly: Recurrence(.year)
        }
    }

    func matches(_ r: Recurrence?) -> Bool {
        guard let r, r.interval == 1, !r.afterCompletion else { return false }
        return switch self {
        case .daily: r.unit == .day
        case .weekdays: r.unit == .week && r.weekdays == Weekday.weekdays
        case .weekly: r.unit == .week && r.weekdays.count <= 1
        case .monthly: r.unit == .month
        case .yearly: r.unit == .year
        }
    }
}

/// Every Day · Every Weekday · … · Never, with a checkmark on the current rule.
struct RepeatMenuItems: View {
    let current: Recurrence?
    let choose: (Recurrence?) -> Void

    var body: some View {
        ForEach(RepeatPreset.allCases) { preset in
            Toggle(isOn: Binding(get: { preset.matches(current) }, set: { _ in choose(preset.rule) })) { Text(preset.label) }
        }
        if let current, !RepeatPreset.allCases.contains(where: { $0.matches(current) }) {
            Toggle(isOn: .constant(true)) { Text(current.displayText) }
        }
        if current != nil {
            Divider()
            Button("Never", systemImage: "xmark.circle") { choose(nil) }
        }
    }
}

extension AppModel {
    func setRepeat(_ id: String, _ rule: Recurrence?) {
        update(Todo.self, id: id) { $0.setRepeat(rule) }
    }

    /// The todo's rule. It is not in the query projection (`TodoItem.repeats` only says there is one).
    func repeatRule(of todo: TodoItem) -> Recurrence? {
        guard todo.repeats else { return nil }
        return (try? store.record(Todo.self, id: todo.recordID))?.repeats
    }
}

/// How a todo repeats: a menu of common rules, then the details of the chosen one.
struct RepeatSection: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [TodoItem]

    init(todoID: String) {
        self.todoID = todoID
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        // The rule is not in the query projection; read the record (it changes with the item).
        let todo = items.first.flatMap { _ in try? model.store.record(Todo.self, id: todoID) }
        if let todo {
            let rule = todo.repeats
            // A rule from another app or a newer version: kept in the file unless it is replaced here.
            let unreadable = rule == nil && todo.recurrence != .null
            Section {
                LabeledContent {
                    Menu {
                        RepeatMenuItems(current: rule) { model.setRepeat(todoID, $0) }
                        if unreadable {
                            Divider()
                            Button("Never", systemImage: "xmark.circle") { model.setRepeat(todoID, nil) }
                        }
                    } label: {
                        Text(rule?.displayText ?? (unreadable ? String(localized: "Custom rule") : String(localized: "Never")))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Label("Repeat", systemImage: "repeat")
                }
                if let rule { details(rule) }
            } footer: {
                if let rule, let next = nextText(todo, rule) {
                    Text(next)
                } else if unreadable {
                    Text("This version of Notebook can’t read the rule in the file. It is kept as it is, but completing the todo won’t repeat it.")
                }
            }
        }
    }

    @ViewBuilder private func details(_ rule: Recurrence) -> some View {
        Stepper(value: Binding(get: { rule.interval }, set: { n in set(rule) { $0.interval = n } }), in: 1...99) {
            HStack {
                Text("Every")
                Text("\(rule.interval)").monospacedDigit().foregroundStyle(.secondary)
                Picker("Unit", selection: Binding(get: { rule.unit }, set: { unit in
                    model.setRepeat(todoID, Recurrence(unit, interval: rule.interval, afterCompletion: rule.afterCompletion))
                })) {
                    ForEach(Recurrence.Unit.allCases, id: \.self) { Text($0.label(rule.interval)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        .accessibilityValue(Text(rule.displayText))
        if rule.unit == .week && !rule.afterCompletion {
            WeekdayPicker(selected: rule.weekdays) { days in set(rule) { $0.weekdays = days } }
        }
        if rule.unit == .month && !rule.afterCompletion {
            Picker("Day of the month", selection: Binding(get: { rule.day ?? 1 }, set: { d in set(rule) { $0.day = d } })) {
                ForEach(1...30, id: \.self) { Text("\($0)").tag($0) }
                Text("Last day").tag(31)
            }
        }
        Toggle("Count from completion", isOn: Binding(get: { rule.afterCompletion }, set: { on in
            model.setRepeat(todoID, Recurrence(rule.unit, interval: rule.interval, afterCompletion: on))
        }))
    }

    private func set(_ rule: Recurrence, _ change: (inout Recurrence) -> Void) {
        var r = rule
        change(&r)
        model.setRepeat(todoID, r)
    }

    private func nextText(_ todo: Todo, _ rule: Recurrence) -> String? {
        guard todo.status.isOpen else { return nil }
        let today = LocalDate.today()
        let next = rule.next(anchor: (todo.start ?? todo.deadline)?.day ?? today, completed: today)
        return String(localized: "If you complete it today, the next one is on \(next.startOfDay().formatted(date: .abbreviated, time: .omitted)).")
    }
}

/// Seven round day buttons; at least one stays on.
struct WeekdayPicker: View {
    let selected: Set<Weekday>
    let onChange: (Set<Weekday>) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The days wrap onto more rows at the largest text sizes.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(FlowLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(Weekday.inLocalOrder, id: \.self) { day in
                let on = selected.contains(day)
                Button {
                    let new = on ? selected.subtracting([day]) : selected.union([day])
                    if !new.isEmpty { onChange(new) }
                } label: {
                    Text(day.shortName)
                        .font(.footnote.weight(on ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.vertical, 7)
                        .padding(.horizontal, typeSize.isAccessibilitySize ? 12 : 2)
                        .frame(maxWidth: typeSize.isAccessibilitySize ? nil : .infinity)
                        .foregroundStyle(on ? model.appearance.accentColor : Color.primary)
                        .background(on ? model.appearance.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(day.fullName))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
