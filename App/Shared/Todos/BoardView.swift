import NotebookCore
import NotebookData
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The board layout: a column per status (or priority, or project) with a card per todo.
/// Cards are dragged between columns and within one; every move is also in their menu.
/// Once you make sections, they run across the columns as horizontal bands (BoardSectionsView.swift).
struct BoardView: View {
    let data: TodoScreenData
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @State private var drag = BoardDrag()
    @Query(filter: #Predicate<BoardSectionItem> { $0.deletedAt == nil }) private var sectionItems: [BoardSectionItem]
    /// Where the "Add Todo" field is open.
    @State private var composing: BoardSpot?
    /// iPhone: the column in the middle.
    @State private var current: TodoGroupKey?
    @State private var position = ScrollPosition(edge: .leading)
    @State private var width: CGFloat = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let columns = data.boardColumns(statusBefore: model.statusBefore)
        let sections = sectionItems.sortedByOrder()
        // Without sections there is no "Other" either: the board is just its columns.
        let lanes = sections.isEmpty ? [] : columns.lanes(in: sections.map(\.recordID))
        // What the keyboard walks: each column's cards from the top down, without those folded away.
        let visible = lanes.isEmpty ? columns : columns.indices.map { c in
            BoardColumn(key: columns[c].key, todos: lanes.filter { !collapsed.contains($0.id) }.flatMap { $0.columns[c].todos })
        }
        // One column at a time, with the next one peeking in.
        let isNarrow = width < 560
        VStack(spacing: 0) {
            if isNarrow {
                BoardPills(columns: columns, current: current ?? columns.first?.key, titles: data.projectTitles, drag: drag, show: { show($0, columns) }) { key in
                    drop(on: BoardSpot(column: key), columns.first { $0.key == key })
                }
            }
            if lanes.isEmpty {
                columnBoard(columns, isNarrow: isNarrow)
            } else {
                BoardSectionsView(
                    lanes: lanes, sections: sections, columns: columns, data: data, drag: drag, selected: selected,
                    width: width, columnWidth: Self.columnWidth(width, count: columns.count), isNarrow: isNarrow,
                    collapsed: collapsed, toggle: { toggle($0) },
                    composing: $composing, position: $position, current: $current,
                    open: { open($0) },
                    drop: { drop(on: $0, $1) },
                    hover: { key in if isNarrow { drag.after(.milliseconds(450)) { show(key, columns) } } },
                    move: { move($0, by: $1, in: $2) }
                )
            }
            BoardSectionAdder()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(drag.isActive ? nil : .snappy(duration: 0.25),
                   value: lanes.isEmpty ? columns.map { $0.todos.map(\.recordID) } : lanes.flatMap { $0.columns.map { $0.todos.map(\.recordID) } })
        .overlay {
            if columns.isEmpty { emptyState }
        }
        .onChange(of: shell.focusNewTodo) { composeAtTop(columns, lanes) }
        .onChange(of: drag.isActive) { if !drag.isActive && isNarrow { settle(columns) } }
        .onDisappear { shell.focusedTodo = nil }
        #if os(macOS)
        // Cards and buttons take their own clicks; this is for the space between and below them.
        .contentShape(Rectangle())
        .onTapGesture { deselect() }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard !NSApp.isTyping else { return .ignored }
            return press.modifiers.contains(.option) ? moveSelected(press.key, columns, lanes) : select(press.key, visible)
        }
        .onKeyPress(.return) {
            guard !NSApp.isTyping, let id = shell.focusedTodo, shell.openItem != .todo(id) else { return .ignored }
            shell.open(.todo(id))
            return .handled
        }
        .onKeyPress(.escape) {
            guard shell.detail != nil else { return .ignored }
            shell.detail = nil
            return .handled
        }
        .onDeleteCommand(perform: selected == nil ? nil : {
            guard let selected else { return }
            let column = visible.first { $0.todos.contains { $0.recordID == selected } }?.todos ?? []
            shell.close([.todo(selected)], in: column.map { .todo($0.recordID) })
            model.trashTodo(selected, undoManager: undoManager)
        })
        // Back from the open todo, whose fields had the keyboard.
        .onChange(of: shell.openItem) {
            guard shell.openItem == nil else { return }
            Task { if !NSApp.isTyping { isFocused = true } }
        }
        .onChange(of: composing) {
            guard composing == nil else { return }
            // The arrows work again at once, unless the field closed because you went to another one.
            Task { if !NSApp.isTyping { isFocused = true } }
        }
        #endif
    }

    /// Without sections: each column has its own cards and scrolls by itself.
    private func columnBoard(_ columns: [BoardColumn], isNarrow: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(columns) { column in
                    BoardColumnView(
                        column: column, data: data, drag: drag, selected: selected,
                        // The pills above already name the column.
                        showsHeader: !isNarrow,
                        composing: $composing,
                        open: { open($0) },
                        drop: { drop(on: BoardSpot(column: column.key), column) },
                        // Holding a card over the column that peeks in brings that one to the middle.
                        hover: { if isNarrow { drag.after(.milliseconds(450)) { show(column.key, columns) } } },
                        move: { move($0, by: $1, in: column) }
                    )
                    .containerRelativeFrame(.horizontal) { length, _ in Self.columnWidth(length, count: columns.count) }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.top, isNarrow ? 4 : 12)
            .padding(.bottom, 12)
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: isNarrow ? .always : .never))
        // By offset, not by `scrollPosition(id:)`: with that, going to a column that was asked for before
        // does nothing, though you have swiped away since.
        .scrollPosition($position)
        .onScrollGeometryChange(for: Int.self) { [count = columns.count] scroll in
            Int((scroll.contentOffset.x / (Self.columnWidth(scroll.containerSize.width, count: count) + 12)).rounded())
        } action: { _, index in
            current = columns.indices.contains(index) ? columns[index].key : nil
        }
    }

    // MARK: Sections

    private var collapsed: Set<String> { Set(model.views[data.selection].collapsedSections) }

    private func toggle(_ lane: String) {
        var ids = collapsed
        if ids.remove(lane) == nil { ids.insert(lane) }
        withAnimation(.snappy(duration: 0.25)) { model.views[data.selection].collapsedSections = ids.sorted() }
    }

    /// Opens a new-todo field in the first column: in "Other" where there are sections, unless that is folded away.
    private func composeAtTop(_ columns: [BoardColumn], _ lanes: [BoardLane]) {
        guard let key = columns.first(where: { $0.isOrdered })?.key else { return }
        if lanes.isEmpty {
            composing = BoardSpot(column: key)
            return
        }
        let other = BoardLane.other
        let lane = !collapsed.contains(other) ? other : lanes.first { !collapsed.contains($0.id) }?.id ?? other
        if collapsed.contains(lane) { toggle(lane) }
        composing = BoardSpot(column: key, section: lane)
    }

    nonisolated private static func columnWidth(_ length: CGFloat, count: Int) -> CGFloat {
        guard length >= 560 else { return max(length * 0.86, 240) }
        // Three columns stay in view together, also beside something open.
        let least: CGFloat = count <= 3 ? 200 : 250
        let count = CGFloat(max(count, 1))
        return min(max((length - 32 - 12 * (count - 1)) / count, least), 420)
    }

    private func show(_ key: TodoGroupKey, _ columns: [BoardColumn]) {
        guard let index = columns.firstIndex(where: { $0.key == key }) else { return }
        withAnimation(.snappy(duration: 0.3)) {
            position.scrollTo(x: CGFloat(index) * (Self.columnWidth(width, count: columns.count) + 12))
        }
    }

    /// Holding a card at the edge scrolls the board, which may then rest between two columns.
    private func settle(_ columns: [BoardColumn]) {
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !drag.isActive, let current { show(current, columns) }
        }
    }

    private var selected: String? {
        if case .todo(let id) = shell.openItem { return id }
        return shell.focusedTodo
    }

    private func open(_ id: String) {
        #if os(macOS)
        isFocused = true
        shell.focusedTodo = id
        #endif
        shell.open(.todo(id))
    }

    /// Only a board by project can be without columns.
    private var emptyState: some View {
        ContentUnavailableView(data.options.isFiltering ? "Nothing matches" : "No todos yet", systemImage: "rectangle.split.3x1")
            .allowsHitTesting(false)
    }

    // MARK: Moving

    /// - Parameter cell: the column, or the part of it in one section; nil is a section's header, which keeps the column.
    private func drop(on spot: BoardSpot, _ cell: BoardColumn?) {
        guard let id = drag.id else { return drag.end() }
        let index = drag.index
        withAnimation(.snappy(duration: 0.25)) {
            if let cell {
                // Within one column there is nothing to do unless the order is yours to give.
                if drag.source != spot || (index != nil && cell.isOrdered) {
                    model.moveCard(id, to: cell.key, at: data.isManual && cell.isOrdered ? index : nil, among: cell.openIDs(model),
                                   undoManager: undoManager, also: spot.place)
                }
            } else if let section = spot.section {
                model.move([id], toSection: section == BoardLane.other ? nil : section, undoManager: undoManager)
            }
            drag.end()
        }
    }

    /// The menu's and keyboard's way to change the order: -1 is up, 1 down, `Int.min` to the top, `Int.max` to the bottom.
    private func move(_ id: String, by step: Int, in column: BoardColumn) {
        let ids = column.openIDs(model)
        guard data.isManual, let at = ids.firstIndex(of: id) else { return }
        let to = step == .min ? 0 : step == .max ? ids.count - 1 : min(max(at + step, 0), ids.count - 1)
        guard to != at else { return }
        withAnimation(.snappy(duration: 0.2)) {
            model.moveCard(id, to: column.key, at: to, among: ids.filter { $0 != id }, undoManager: undoManager)
        }
    }

    #if os(macOS)
    /// Lets go of the chosen card, and closes it where it is open over the board (the menu bar popup).
    private func deselect() {
        isFocused = true
        shell.focusedTodo = nil
        if case .todo = shell.detail { shell.detail = nil }
    }

    private func position(_ columns: [BoardColumn]) -> (column: Int, row: Int)? {
        guard let selected else { return nil }
        for (c, column) in columns.enumerated() {
            if let r = column.todos.firstIndex(where: { $0.recordID == selected }) { return (c, r) }
        }
        return nil
    }

    /// Arrows go through the cards; a todo open beside the board (in the menu bar popup) follows.
    private func select(_ key: KeyEquivalent, _ columns: [BoardColumn]) -> KeyPress.Result {
        guard let at = position(columns) else {
            guard let first = columns.first(where: { !$0.todos.isEmpty })?.todos.first else { return .ignored }
            choose(first.recordID)
            return .handled
        }
        var (c, r) = at
        switch key {
        case .upArrow: r -= 1
        case .downArrow: r += 1
        default:
            let next = key == .leftArrow ? columns.indices.prefix(c).reversed().map { $0 } : Array(columns.indices.dropFirst(c + 1))
            guard let to = next.first(where: { !columns[$0].todos.isEmpty }) else { return .handled }
            c = to
            r = min(r, columns[c].todos.count - 1)
        }
        if columns[c].todos.indices.contains(r) { choose(columns[c].todos[r].recordID) }
        return .handled
    }

    private func choose(_ id: String) {
        shell.focusedTodo = id
        if shell.detail != nil && !shell.opensTodosInDialog { shell.detail = .todo(id) }
    }

    /// ⌥ with an arrow moves the card itself.
    private func moveSelected(_ key: KeyEquivalent, _ columns: [BoardColumn], _ lanes: [BoardLane]) -> KeyPress.Result {
        guard let at = position(columns) else { return .ignored }
        let id = columns[at.column].todos[at.row].recordID
        // With sections a card moves within its own; its menu changes the section.
        let own = lanes.first { $0.columns[at.column].todos.contains { $0.recordID == id } }?.columns ?? columns
        switch key {
        case .upArrow: move(id, by: -1, in: own[at.column])
        case .downArrow: move(id, by: 1, in: own[at.column])
        default:
            let c = at.column + (key == .leftArrow ? -1 : 1)
            guard columns.indices.contains(c) else { return .handled }
            let target = own[c]
            withAnimation(.snappy(duration: 0.25)) {
                model.moveCard(id, to: target.key, at: data.isManual && target.isOrdered ? 0 : nil, among: target.openIDs(model), undoManager: undoManager)
            }
        }
        return .handled
    }
    #endif
}

extension BoardColumn {
    /// The cards that have a place in the manual order.
    @MainActor
    func openIDs(_ model: AppModel) -> [String] {
        todos.filter { $0.isOpen || model.lingering.contains($0.recordID) }.map(\.recordID)
    }
}

extension TodoScreenData {
    func boardColumns(statusBefore: [String: TodoStatus]) -> [BoardColumn] {
        todos.columns(by: grouping, showsCompleted: options.showsCompleted ?? (grouping == .status), projects: projects,
                      alwaysShown: options.isFiltering ? [] : Set(areaProjects.map(\.recordID)), today: today, statusBefore: statusBefore)
    }
}

extension EnvironmentValues {
    /// Room to leave under the last row for a button that floats over it.
    @Entry var roomBelow: CGFloat = 0
}

// MARK: - Drag

/// A place on a board: a column, a section, or a column within a section.
struct BoardSpot: Hashable {
    /// Nil for a section's header.
    var column: TodoGroupKey?
    /// Nil on a board without sections; `BoardLane.other` is "Other".
    var section: String?

    /// What being here says about a todo's section.
    func place(_ todo: inout Todo) {
        if let section { todo.section = section == BoardLane.other ? nil : section }
    }
}

/// The card being dragged and where it would land.
@MainActor
@Observable
final class BoardDrag {
    private(set) var id: String?
    /// Where it came from.
    private(set) var source: BoardSpot?
    /// The drag has begun. A long press only lifts the card (its menu may open instead).
    private(set) var isActive = false
    /// The place under it.
    private(set) var target: BoardSpot?
    /// Its place there; nil when the column's order decides.
    private(set) var index: Int?
    private(set) var height: CGFloat = 60
    @ObservationIgnored var heights: [String: CGFloat] = [:]
    @ObservationIgnored private var delayed: Task<Void, Never>?

    func lift(_ id: String, from source: BoardSpot) {
        end()
        self.id = id
        self.source = source
        height = heights[id] ?? 60
    }

    func begin() {
        if id != nil && !isActive { isActive = true }
    }

    func hover(_ spot: BoardSpot, at index: Int?) {
        begin()
        guard target != spot || self.index != index else { return }
        withAnimation(.snappy(duration: 0.18)) {
            target = spot
            self.index = index
        }
    }

    func leave(_ spot: BoardSpot) {
        delayed?.cancel()
        guard target == spot else { return }
        withAnimation(.snappy(duration: 0.18)) {
            target = nil
            index = nil
        }
    }

    func end() {
        delayed?.cancel()
        id = nil
        source = nil
        isActive = false
        target = nil
        index = nil
    }

    /// The place the card would get among a column's cards.
    ///
    /// - Parameter y: the pointer, measured from where `top` is measured from.
    /// - Parameter top: where the first card starts.
    func index(at y: CGFloat, from top: CGFloat, in column: BoardColumn, shown: [TodoItem], spot: BoardSpot, isManual: Bool) -> Int? {
        // The newest completed todo is first, so that is where it will be.
        if !column.isOrdered { return source == spot ? nil : 0 }
        guard isManual else { return nil }
        var top = top, n = 0
        // Completed cards (in columns by priority or project) stay below the open ones.
        for todo in shown where todo.recordID != id && todo.isOpen {
            let height = heights[todo.recordID] ?? 60
            if y < top + height / 2 { break }
            top += height + BoardStyle.gap
            n += 1
        }
        return n
    }

    /// Runs once the card has stayed where it is for a moment.
    func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) {
        delayed?.cancel()
        delayed = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { action() }
        }
    }
}

/// Lets a view be dragged as a todo card.
private struct DragsCard: ViewModifier {
    let id: String
    let source: BoardSpot
    let drag: BoardDrag

    func body(content: Content) -> some View {
        content
            .onDrag {
                drag.lift(id, from: source)
                return NSItemProvider(object: DragPayload.todo(id) as NSString)
            }
            .onDragSessionUpdated { session in
                switch session.phase {
                // iOS may reuse what an earlier drag of the card provided, without asking `onDrag` again.
                case .initial: if drag.id != id { drag.lift(id, from: source) }
                case .active:
                    if drag.id != id { drag.lift(id, from: source) }
                    drag.begin()
                case .ended: withAnimation(.snappy(duration: 0.2)) { drag.end() }
                default: break
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if drag.id != id { drag.heights[id] = $0 } }
    }
}

private extension View {
    /// The lifted card has the card's rounded corners.
    func cardPreviewShape() -> some View {
        let shape = RoundedRectangle(cornerRadius: BoardStyle.corner)
        #if os(iOS)
        return contentShape(.dragPreview, shape).contentShape(.contextMenuPreview, shape)
        #else
        return contentShape(.dragPreview, shape)
        #endif
    }
}

// MARK: - Column

/// Where a column's cards are, for finding the place under the pointer.
@MainActor
private final class ColumnGeometry {
    var top: CGFloat = 0
    var height: CGFloat = 0
    var offset: CGFloat = 0
    var contentHeight: CGFloat = 0
    var scrolling: Task<Void, Never>?
    var revealing: Task<Void, Never>?
}

private struct BoardColumnView: View {
    let column: BoardColumn
    let data: TodoScreenData
    let drag: BoardDrag
    let selected: String?
    let showsHeader: Bool
    @Binding var composing: BoardSpot?
    let open: (String) -> Void
    let drop: () -> Void
    let hover: () -> Void
    let move: (String, Int) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.roomBelow) private var roomBelow
    @State private var limit = 60
    @State private var geometry = ColumnGeometry()
    @State private var position = ScrollPosition()

    private var spot: BoardSpot { BoardSpot(column: column.key) }
    private var isTarget: Bool { drag.target == spot }

    var body: some View {
        let space = "column"
        VStack(spacing: 0) {
            if showsHeader {
                BoardColumnHeader(column: column, data: data, add: BoardCell.canAdd(column, data) ? { compose() } : nil)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        BoardCell(column: column, spot: spot, data: data, drag: drag, selected: selected, limit: $limit,
                                  composing: $composing, open: open, move: move)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, showsHeader ? 2 : 8)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .scrollTargetLayout()
                }
                .contentMargins(.bottom, roomBelow, for: .scrollContent)
                .scrollPosition($position)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.y, $0.contentSize.height, $0.containerSize.height] } action: { old, new in
                    (geometry.offset, geometry.contentHeight, geometry.height) = (new[0], new[1], new[2])
                    // The new-todo field stays in view as it opens, grows, gets a card above it or a keyboard below.
                    if composing == spot, old[1...] != new[1...] { reveal(proxy) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(space)).minY } action: { geometry.top = $0 }
            }
        }
        .coordinateSpace(.named(space))
        .background(isTarget ? model.appearance.accentColor.opacity(0.08) : model.appearance.surfaces.lane, in: lane)
        .overlay(lane.strokeBorder(isTarget ? model.appearance.accentColor.opacity(0.5) : .clear, lineWidth: 1.5))
        .clipShape(lane)
        .contentShape(lane)
        .onDrop(of: [.plainText], delegate: ColumnDrop(column: column, data: data, drag: drag, geometry: geometry, position: $position,
                                                       shown: Array(column.todos.prefix(limit)), drop: drop, hover: hover))
        .onChange(of: selected) { _, id in
            guard let id, column.todos.contains(where: { $0.recordID == id }) else { return }
            withAnimation(.snappy(duration: 0.2)) { position.scrollTo(id: id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(column.key.title(projects: data.projectTitles)), ^[\(column.todos.count) todo](inflect: true)"))
    }

    private var lane: RoundedRectangle { RoundedRectangle(cornerRadius: 14) }

    /// Shows the whole new-todo field. The system scrolls too when the field gets the focus, but only as far
    /// as its text, so this comes after it as well.
    private func reveal(_ proxy: ScrollViewProxy) {
        geometry.revealing?.cancel()
        geometry.revealing = Task {
            for delay in [60, 350] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, composing == spot else { return }
                withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(BoardCell.composerID, anchor: .bottom) }
            }
        }
    }

    private func compose() {
        withAnimation(.snappy(duration: 0.2)) { composing = spot }
    }
}

/// The name of a column and how many cards it has.
struct BoardColumnHeader: View {
    let column: BoardColumn
    let data: TodoScreenData
    /// Nil leaves out the + button.
    var add: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: column.key.symbol).foregroundStyle(column.key.color).imageScale(.medium).accessibilityHidden(true)
                Text(column.key.title(projects: data.projectTitles)).fontWeight(.semibold).lineLimit(1)
                Text(column.todos.count, format: .number)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let add {
                Button("Add Todo", systemImage: "plus", action: add)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Add a todo to this column")
            }
        }
        .font(.callout)
    }
}

/// The cards of one column, or of its part in one section, with what is below them. Goes into a `VStack`.
struct BoardCell: View {
    let column: BoardColumn
    let spot: BoardSpot
    let data: TodoScreenData
    let drag: BoardDrag
    let selected: String?
    /// Long columns show their first cards, and more on request.
    @Binding var limit: Int
    @Binding var composing: BoardSpot?
    let open: (String) -> Void
    let move: (String, Int) -> Void
    /// Sections are many and mostly short: an empty one says nothing.
    var showsEmptyText = true

    @Environment(AppModel.self) private var model
    @State private var showsOlder = false

    static let composerID = "composer"

    static func canAdd(_ column: BoardColumn, _ data: TodoScreenData) -> Bool {
        // An area without projects has nowhere to put a todo.
        if case .area = data.selection, data.areaProjects.isEmpty { return false }
        return column.key != .status(.done)
    }

    var body: some View {
        cards
        footer
    }

    // MARK: Cards

    @ViewBuilder private var cards: some View {
        let shown = Array(column.todos.prefix(limit))
        let others = shown.filter { $0.recordID != drag.id }
        let slotIndex = drag.target == spot ? drag.index : nil
        ForEach(shown) { todo in
            if let slotIndex, slotIndex < others.count, others[slotIndex].recordID == todo.recordID { slot }
            card(todo)
        }
        if let slotIndex, slotIndex >= others.count { slot }
        if column.todos.count > limit {
            Button("Show \(min(column.todos.count - limit, 60)) More") { limit += 60 }
                .buttonStyle(.borderless)
                .font(.callout)
                .padding(.vertical, 6)
        }
        if showsEmptyText && others.isEmpty && slotIndex == nil && composing != spot {
            Text(emptyText)
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 18)
                .transition(.opacity)
        }
    }

    /// The gap that shows where the card will land.
    private var slot: some View {
        RoundedRectangle(cornerRadius: BoardStyle.corner)
            .fill(model.appearance.accentColor.opacity(0.10))
            .strokeBorder(model.appearance.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(height: drag.height)
            .padding(.bottom, BoardStyle.gap)
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    private func card(_ todo: TodoItem) -> some View {
        let id = todo.recordID
        let isDragged = drag.isActive && drag.id == id
        // Once it is over a column the slot stands for it; until then it stays, faded.
        let isAway = isDragged && drag.target != nil && (drag.target != spot || drag.index != nil)
        return row(todo)
            .opacity(isDragged ? (isAway ? 0 : 0.35) : 1)
            .padding(.bottom, BoardStyle.gap)
            .frame(height: isAway ? 0 : nil, alignment: .top)
            .clipped(antialiased: isAway)
            .id(id)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func row(_ todo: TodoItem) -> some View {
        BoardCardRow(todo: todo, column: column, spot: spot, data: data, drag: drag, isSelected: selected == todo.recordID, open: open, move: move)
    }

    // MARK: Below the cards

    @ViewBuilder private var footer: some View {
        if Self.canAdd(column, data) {
            if composing == spot {
                InlineComposer(data: data, givesProject: { if case .project = column.key { true } else { false } }(),
                               place: { column.key.apply(to: &$0); spot.place(&$0) }) { if composing == spot { composing = nil } }
                    .id(Self.composerID)
                    .transition(.opacity)
            } else {
                Button { withAnimation(.snappy(duration: 0.2)) { composing = spot } } label: {
                    Label("Add Todo", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        if !column.older.isEmpty {
            if showsOlder {
                ForEach(column.older.prefix(limit)) { todo in
                    row(todo).padding(.bottom, BoardStyle.gap)
                }
            }
            Button(showsOlder ? "Hide Older" : "Show \(column.older.count) Older") { withAnimation(.snappy(duration: 0.2)) { showsOlder.toggle() } }
                .buttonStyle(.borderless)
                .font(.callout)
                .padding(.vertical, 6)
        }
    }

    private var emptyText: LocalizedStringKey {
        switch column.key {
        case .status(.inProgress): "Drag a todo here when you start on it."
        case .status(.done): "Todos you complete stay here for 7 days."
        default: "No todos"
        }
    }
}

/// A card with what a click, its menu and VoiceOver do.
private struct BoardCardRow: View {
    let todo: TodoItem
    let column: BoardColumn
    let spot: BoardSpot
    let data: TodoScreenData
    let drag: BoardDrag
    let isSelected: Bool
    let open: (String) -> Void
    let move: (String, Int) -> Void
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        let id = todo.recordID
        let canMove = data.isManual && column.isOrdered && todo.isOpen
        TodoCard(todo: todo, projectTitle: data.grouping == .project ? nil : data.projectTitle(todo), today: data.today,
                 subtasks: data.subtasks[id], isSelected: isSelected)
            .onTapGesture { open(id) }
            .cardPreviewShape()
            .pickDatePopover(todo)
            .contextMenu {
                if canMove {
                    Menu("Move", systemImage: "arrow.up.arrow.down") {
                        Button("To Top", systemImage: "arrow.up.to.line") { move(id, .min) }
                        Button("Up", systemImage: "arrow.up") { move(id, -1) }
                        Button("Down", systemImage: "arrow.down") { move(id, 1) }
                        Button("To Bottom", systemImage: "arrow.down.to.line") { move(id, .max) }
                    }
                }
                TodoMenuItems(todoID: id)
            }
            // Right after the menu: with anything between them a long press only ever opens the menu.
            .modifier(DragsCard(id: id, source: spot, drag: drag))
            .accessibilityElement(children: .contain)
            .accessibilityAction { open(id) }
            .accessibilityActions {
                if canMove {
                    Button("Move Up") { move(id, -1) }
                    Button("Move Down") { move(id, 1) }
                }
            }
    }
}

/// Finds the place under the pointer, and scrolls the column when it is near its top or bottom.
private struct ColumnDrop: DropDelegate {
    let column: BoardColumn
    let data: TodoScreenData
    let drag: BoardDrag
    let geometry: ColumnGeometry
    @Binding var position: ScrollPosition
    let shown: [TodoItem]
    let drop: () -> Void
    let hover: () -> Void

    /// Only this board's own cards.
    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }

    func dropEntered(info: DropInfo) {
        update(info.location.y)
        hover()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info.location.y)
        scrollIfNeeded(info.location.y)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        geometry.scrolling?.cancel()
        drag.leave(BoardSpot(column: column.key))
    }

    func performDrop(info: DropInfo) -> Bool {
        geometry.scrolling?.cancel()
        guard drag.id != nil else { return false }
        drop()
        return true
    }

    private func update(_ y: CGFloat) {
        let spot = BoardSpot(column: column.key)
        drag.hover(spot, at: drag.index(at: y - geometry.top + geometry.offset, from: 2, in: column, shown: shown, spot: spot, isManual: data.isManual))
    }

    private func scrollIfNeeded(_ y: CGFloat) {
        geometry.scrolling?.cancel()
        let edge: CGFloat = 44, inside = y - geometry.top
        let step: CGFloat = inside < edge ? -6 : inside > geometry.height - edge ? 6 : 0
        guard step != 0, geometry.contentHeight > geometry.height else { return }
        geometry.scrolling = Task { @MainActor in
            while !Task.isCancelled {
                let end = geometry.contentHeight - geometry.height
                let next = min(max(geometry.offset + step, 0), max(end, 0))
                guard next != geometry.offset else { return }
                position.scrollTo(y: next)
                geometry.offset = next
                update(y)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

// MARK: - iPhone: the columns by name

/// The columns by name above the board: tap one to go there, or drop a card on it.
private struct BoardPills: View {
    let columns: [BoardColumn]
    let current: TodoGroupKey?
    let titles: [String: String]
    let drag: BoardDrag
    let show: (TodoGroupKey) -> Void
    let drop: (TodoGroupKey) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(columns) { pill($0).id($0.key) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .contentMargins(.bottom, 0, for: .scrollContent)
            .onChange(of: current) { _, key in withAnimation { proxy.scrollTo(key) } }
        }
    }

    private func pill(_ column: BoardColumn) -> some View {
        let accent = model.appearance.accentColor
        let isCurrent = column.key == current, isTarget = drag.target == BoardSpot(column: column.key) && drag.isActive
        return Button { show(column.key) } label: {
            HStack(spacing: 5) {
                Image(systemName: column.key.symbol).foregroundStyle(column.key.color).imageScale(.small).accessibilityHidden(true)
                Text(column.key.title(projects: titles)).lineLimit(1)
                Text(column.todos.count, format: .number).monospacedDigit().foregroundStyle(isCurrent ? accent.opacity(0.7) : .secondary)
            }
            .font(.subheadline.weight(isCurrent ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isCurrent ? accent : .primary)
            .background(isCurrent || isTarget ? accent.opacity(isTarget ? 0.25 : 0.14) : Color.secondary.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onDrop(of: [.plainText], delegate: PillDrop(key: column.key, isOrdered: column.isOrdered, drag: drag, show: show, drop: drop))
    }
}

/// A card held over a pill shows that column; dropped there, it goes to the top.
private struct PillDrop: DropDelegate {
    let key: TodoGroupKey
    let isOrdered: Bool
    let drag: BoardDrag
    let show: (TodoGroupKey) -> Void
    let drop: (TodoGroupKey) -> Void

    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }
    func dropEntered(info: DropInfo) {
        drag.hover(BoardSpot(column: key), at: 0)
        drag.after(.milliseconds(350)) { show(key) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { drag.leave(BoardSpot(column: key)) }
    func performDrop(info: DropInfo) -> Bool {
        guard drag.id != nil else { return false }
        drop(key)
        return true
    }
}
