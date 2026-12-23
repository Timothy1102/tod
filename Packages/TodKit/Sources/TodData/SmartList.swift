import Foundation
import TodCore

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
            return members.sortedByCompletion()
        case .upcoming:
            return members.sorted(reading: { ($0.nextDate(after: today), $0.order, $0.recordID) }, by: <)
        case .today:
            // Overdue first, then manual order.
            return members.sorted(reading: { ($0.isOverdue(today: today, lingering: lingering) ? 0 : 1, $0.order, $0.recordID) }, by: <)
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
        sorted(reading: { ($0.order, $0.recordID) }, by: <)
    }
}

extension Sequence where Element == TodoItem {
    /// Completed (or cancelled) last comes first.
    func sortedByCompletion() -> [TodoItem] { sorted(reading: { $0.completedAt ?? $0.updated }, by: >) }
}

extension Sequence {
    /// Sorts index items by a key that is read once for each of them.
    ///
    /// Use it instead of `sorted(by:)`: reading a stored value from SwiftData is slow, and comparing the items
    /// themselves reads it again for every comparison. That was a third of the work after each edit.
    public func sorted<Key>(reading key: (Element) -> Key, by comesFirst: (Key, Key) -> Bool) -> [Element] {
        map { (key: key($0), item: $0) }.sorted { comesFirst($0.key, $1.key) }.map(\.item)
    }
}
