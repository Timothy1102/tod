import Foundation
import NotebookCore

/// The built-in todo lists. Membership is computed from each todo's fields; nothing is stored.
public enum SmartList: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case inbox, today, upcoming, anytime, someday, logbook

    public var id: String { rawValue }

    /// Whether a top-level, not-deleted todo belongs in this list on `today`.
    ///
    /// `lingering` todos were just completed: they stay where they were (as if still open) for a moment,
    /// so the checkmark can be seen and undone before the row leaves.
    public func includes(_ t: TodoItem, today: LocalDate, lingering: Set<String> = []) -> Bool {
        guard t.deletedAt == nil, t.parentID == nil else { return false }
        let open = t.isOpen || lingering.contains(t.recordID)
        if self == .logbook { return !t.isOpen && !lingering.contains(t.recordID) }
        guard open else { return false }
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
    public func filter(_ todos: [TodoItem], today: LocalDate, lingering: Set<String> = []) -> [TodoItem] {
        let members = todos.filter { includes($0, today: today, lingering: lingering) }
        switch self {
        case .logbook:
            return members.sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
        case .upcoming:
            return members.sorted {
                let a = $0.nextDate(after: today), b = $1.nextDate(after: today)
                return a != b ? a < b : ($0.order, $0.recordID) < ($1.order, $1.recordID)
            }
        case .today:
            // Overdue first, then manual order.
            return members.sorted {
                let a = $0.isOverdue(today: today, lingering: lingering), b = $1.isOverdue(today: today, lingering: lingering)
                return a != b ? a : ($0.order, $0.recordID) < ($1.order, $1.recordID)
            }
        default:
            return members.sortedByOrder()
        }
    }
}

extension SmartList {
    /// Lists in manual order, which the user can rearrange by dragging.
    public var isReorderable: Bool {
        switch self {
        case .inbox, .today, .anytime, .someday: true
        case .upcoming, .logbook: false
        }
    }
}

extension TodoItem {
    /// The deadline has passed and it is still open.
    public func isOverdue(today: LocalDate, lingering: Set<String> = []) -> Bool {
        (isOpen || lingering.contains(recordID)) && (deadlineDate.map { $0.day < today } ?? false)
    }

    /// The first start or deadline after `today` (for sorting Upcoming).
    public func nextDate(after today: LocalDate) -> PlanDate {
        [startDate, deadlineDate].compactMap { $0 }.filter { $0.day > today }.min()
            ?? PlanDate(LocalDate(year: 9999, month: 12, day: 31))
    }
}

/// Items with a fractional-index `order` key.
///
/// Sort them with `sortedByOrder()`, not a SwiftData `SortDescriptor`: the store compares strings
/// case-insensitively, while the keys are ordered by their ASCII bytes ("V" < "k").
public protocol ManuallyOrdered {
    var order: String { get }
    var recordID: String { get }
}

extension TodoItem: ManuallyOrdered {}
extension ProjectItem: ManuallyOrdered {}
extension FolderItem: ManuallyOrdered {}
extension AreaItem: ManuallyOrdered {}
extension BoardSectionItem: ManuallyOrdered {}
extension FilterItem: ManuallyOrdered {}

extension Sequence where Element: ManuallyOrdered {
    public func sortedByOrder() -> [Element] {
        sorted { $0.order != $1.order ? $0.order < $1.order : $0.recordID < $1.recordID }
    }
}
