import Foundation
import NotebookCore
import NotebookData
import Observation
import SwiftUI

/// How each list of todos is shown (layout, grouping, order, quick filters), remembered on this device.
@MainActor
@Observable
final class TodoViewStore {
    private static let key = "todoViews"
    private var saved: [String: TodoViewOptions]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: TodoViewOptions].self, from: $0) } ?? [:]
    }

    subscript(_ list: ListSelection) -> TodoViewOptions {
        get {
            var options = list.viewKey.flatMap { saved[$0] } ?? TodoViewOptions()
            if !list.layouts.contains(options.layout) { options.layout = .list }
            return options
        }
        set {
            guard let key = list.viewKey, newValue != self[list] else { return }
            // Lists that look as they do by default take no room.
            saved[key] = newValue == TodoViewOptions() ? nil : newValue
            defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key)
        }
    }

    func binding(_ list: ListSelection) -> Binding<TodoViewOptions> {
        Binding(get: { self[list] }, set: { self[list] = $0 })
    }
}

extension ListSelection {
    fileprivate var viewKey: String? {
        switch self {
        case .smart(let list): "smart:\(list.rawValue)"
        case .project(let id): "project:\(id)"
        case .area(let id): "area:\(id)"
        case .filter(let id): "filter:\(id)"
        default: nil
        }
    }

    /// The layouts that make sense for the list. A calendar of todos without dates would be empty.
    var layouts: [TodoViewOptions.Layout] {
        switch self {
        case .project, .area, .filter, .smart(.upcoming), .smart(.anytime): [.list, .board, .calendar]
        case .smart(.inbox), .smart(.today), .smart(.someday): [.list, .board]
        default: [.list]
        }
    }

    /// What a layout can be grouped by.
    func groupings(for layout: TodoViewOptions.Layout) -> [TodoViewOptions.Grouping] {
        var out: [TodoViewOptions.Grouping] = layout == .board ? [.status, .priority] : [.none, .status, .priority, .date]
        if case .project = self {} else { out.append(.project) }
        return out
    }

    func usualGrouping(for layout: TodoViewOptions.Layout) -> TodoViewOptions.Grouping {
        if layout == .board { return .status }
        switch self {
        // By day.
        case .smart(.upcoming): return .date
        // What is overdue comes first.
        case .smart(.today): return .date
        case .area: return .project
        default: return .none
        }
    }

    /// The order of the list when none was chosen.
    /// - Parameter filter: the saved filter, when this is one.
    func usualSort(filter: SavedFilter?) -> FilterSort {
        switch self {
        case .smart(.upcoming): .date
        case .filter: filter?.sort ?? .date
        default: .manual
        }
    }

    var sorts: [FilterSort] {
        self == .smart(.upcoming) ? FilterSort.allCases.filter { $0 != .manual } : FilterSort.allCases
    }
}

extension TodoViewOptions {
    /// What the current layout is grouped by.
    func grouping(in list: ListSelection) -> Grouping {
        let chosen = layout == .board ? boardGrouping : listGrouping
        // Perhaps chosen in a version that offered more.
        if let chosen, list.groupings(for: layout).contains(chosen) { return chosen }
        return list.usualGrouping(for: layout)
    }

    mutating func setGrouping(_ new: Grouping, in list: ListSelection) {
        let value = new == list.usualGrouping(for: layout) ? nil : new
        if layout == .board { boardGrouping = value } else { listGrouping = value }
    }
}

// MARK: - Words

extension TodoViewOptions.Layout {
    var label: LocalizedStringKey {
        switch self {
        case .list: "List"
        case .board: "Board"
        case .calendar: "Calendar"
        }
    }

    /// For the View menu and the command palette.
    var commandTitle: LocalizedStringResource {
        switch self {
        case .list: "Show as List"
        case .board: "Show as Board"
        case .calendar: "Show as Calendar"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .board: "rectangle.split.3x1"
        case .calendar: "calendar"
        }
    }
}

extension TodoViewOptions.Grouping {
    var label: LocalizedStringKey {
        switch self {
        case .none: "None"
        case .status: "Status"
        case .priority: "Priority"
        case .date: "Date"
        case .project: "Project"
        }
    }
}

extension FilterSort {
    /// The two directions in plain words: the usual one, then the other way round.
    var directions: (usual: LocalizedStringKey, reversed: LocalizedStringKey)? {
        switch self {
        case .manual: nil
        case .date: ("Earliest First", "Latest First")
        case .priority: ("Highest First", "Lowest First")
        case .title: ("A to Z", "Z to A")
        case .created: ("Newest First", "Oldest First")
        }
    }
}

extension TodoGroupKey {
    /// - Parameter projects: titles by ID.
    func title(projects: [String: String]) -> String {
        switch self {
        case .all: ""
        case .status(.todo): String(localized: "To Do")
        case .status(.inProgress): String(localized: "In Progress")
        case .status(.done): String(localized: "Done")
        case .status(.cancelled): String(localized: "Cancelled")
        case .priority(let p): p.title
        case .project(nil): String(localized: "No Project")
        case .project(let id?): (projects[id] ?? "").orUntitled(String(localized: "Untitled Project"))
        case .range(.overdue): String(localized: "Overdue")
        case .range(.today): String(localized: "Today")
        case .range(.tomorrow): String(localized: "Tomorrow")
        case .range(.next7Days): String(localized: "Next 7 Days")
        case .range(.later): String(localized: "Later")
        case .range(.none): String(localized: "No Date")
        case .day(let day): day.headerText
        case .month(let month):
            month.firstDay.startOfDay().formatted(month.year == LocalDate.today().year ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        }
    }

    var symbol: String {
        switch self {
        case .status(let s): s.symbol
        case .priority: "exclamationmark"
        case .project: "folder"
        case .all, .range, .day, .month: "calendar"
        }
    }

    var color: Color {
        switch self {
        case .status(.inProgress): .orange
        case .status(.done): .green
        case .priority(let p): p.color
        default: .secondary
        }
    }
}

extension TodoStatus {
    /// The checkbox.
    var symbol: String {
        switch self {
        case .todo: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        case .cancelled: "xmark.circle.fill"
        }
    }
}
