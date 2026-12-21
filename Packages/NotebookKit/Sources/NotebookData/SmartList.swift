import Foundation
import NotebookCore

/// The built-in todo lists. Membership is computed from each todo's fields; nothing is stored.
public enum SmartList: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case inbox, today, upcoming, anytime, someday, logbook

    public var id: String { rawValue }

    /// Whether a top-level, not-deleted todo belongs in this list on `today`.
    public func includes(_ t: TodoItem, today: LocalDate) -> Bool {
        guard t.deletedAt == nil, t.parentID == nil else { return false }
        if self == .logbook { return !t.isOpen }
        guard t.isOpen else { return false }
        let start = t.startDate?.day, deadline = t.deadlineDate?.day
        let isToday = (start.map { $0 <= today } ?? false) || (deadline.map { $0 <= today } ?? false)
        switch self {
        case .inbox:
            return t.projectID == nil && start == nil && !t.someday
        case .today:
            return isToday
        case .upcoming:
            return !isToday && ((start.map { $0 > today } ?? false) || (deadline.map { $0 > today } ?? false))
        case .anytime:
            return !t.someday && (start.map { $0 <= today } ?? true)
        case .someday:
            return t.someday && !isToday
        case .logbook:
            return false
        }
    }

    /// The list's todos in display order.
    public func filter(_ todos: [TodoItem], today: LocalDate) -> [TodoItem] {
        let members = todos.filter { includes($0, today: today) }
        switch self {
        case .logbook:
            return members.sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
        case .upcoming:
            return members.sorted {
                let a = $0.nextDate(after: today), b = $1.nextDate(after: today)
                return a != b ? a < b : $0.order < $1.order
            }
        case .today:
            // Overdue first, then manual order.
            return members.sorted {
                let a = $0.isOverdue(today: today), b = $1.isOverdue(today: today)
                return a != b ? a : $0.order < $1.order
            }
        default:
            return members.sorted { $0.order < $1.order }
        }
    }
}

extension TodoItem {
    /// The deadline has passed and it is still open.
    public func isOverdue(today: LocalDate) -> Bool {
        isOpen && (deadlineDate.map { $0.day < today } ?? false)
    }

    /// The first start or deadline after `today` (for sorting Upcoming).
    func nextDate(after today: LocalDate) -> PlanDate {
        [startDate, deadlineDate].compactMap { $0 }.filter { $0.day > today }.min()
            ?? PlanDate(LocalDate(year: 9999, month: 12, day: 31))
    }
}
