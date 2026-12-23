import NotebookCore
import NotebookData
import SwiftUI
import UniformTypeIdentifiers

// A board with sections: the column names on top, then a band per section with its part of every column,
// "Other" last. The bands scroll down together and fold away one by one.

/// How far the board is scrolled sideways, so that the section headers can stay where they are.
@MainActor
@Observable
private final class SidewaysScroll {
    var x: CGFloat = 0
}

/// Where the sections are scrolled to, for scrolling them while a card is held near the top or bottom.
@MainActor
private final class SectionsGeometry {
    var height: CGFloat = 0
    var offset: CGFloat = 0
    var contentHeight: CGFloat = 0
    var scrolling: Task<Void, Never>?
}

private let sectionsSpace = "boardSections"

struct BoardSectionsView: View {
    let lanes: [BoardLane]
    /// The sections, in the order of the lanes before "Other".
    let sections: [BoardSectionItem]
    let columns: [BoardColumn]
    let data: TodoScreenData
    let drag: BoardDrag
    let selected: String?
    /// Of the whole board.
    let width: CGFloat
    let columnWidth: CGFloat
    let isNarrow: Bool
    let collapsed: Set<String>
    let toggle: (String) -> Void
    @Binding var composing: BoardSpot?
    @Binding var position: ScrollPosition
    @Binding var current: TodoGroupKey?
    let open: (String) -> Void
    let drop: (BoardSpot, BoardColumn?) -> Void
    let hover: (TodoGroupKey) -> Void
    let move: (String, Int, BoardColumn) -> Void

    @Environment(\.roomBelow) private var roomBelow
    @State private var sideways = SidewaysScroll()
    @State private var geometry = SectionsGeometry()
    @State private var vertical = ScrollPosition()

    private static let spacing: CGFloat = 12
    private static let margin: CGFloat = 16

    private var contentWidth: CGFloat {
        let count = CGFloat(columns.count)
        return max(count * columnWidth + max(count - 1, 0) * Self.spacing + 2 * Self.margin, width)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // On the iPhone the pills above name the columns.
                if !isNarrow { columnNames }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lanes) { lane($0) }
                        }
                        .padding(.horizontal, Self.margin)
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                        .frame(width: contentWidth, alignment: .leading)
                    }
                    .contentMargins(.bottom, roomBelow, for: .scrollContent)
                    .scrollPosition($vertical)
                    .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.y, $0.contentSize.height, $0.containerSize.height] } action: { _, new in
                        (geometry.offset, geometry.contentHeight, geometry.height) = (new[0], new[1], new[2])
                    }
                    .coordinateSpace(.named(sectionsSpace))
                    .onChange(of: selected) { _, id in
                        if let id { withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) } }
                    }
                    .onChange(of: composing) {
                        guard composing != nil else { return }
                        Task {
                            // Once the field is there, and again when a keyboard has made room smaller.
                            for delay in [60, 350] {
                                try? await Task.sleep(for: .milliseconds(delay))
                                withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(BoardCell.composerID) }
                            }
                        }
                    }
                }
            }
            .frame(width: contentWidth, alignment: .leading)
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(ColumnSnapping(step: isNarrow ? columnWidth + Self.spacing : nil))
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
            sideways.x = max(x, 0)
            let index = Int((x / (columnWidth + Self.spacing)).rounded())
            current = columns.indices.contains(index) ? columns[index].key : nil
        }
    }

    private var columnNames: some View {
        HStack(spacing: Self.spacing) {
            ForEach(columns) { column in
                BoardColumnHeader(column: column, data: data)
                    .padding(.horizontal, 6)
                    .frame(width: columnWidth)
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder private func lane(_ lane: BoardLane) -> some View {
        let isCollapsed = collapsed.contains(lane.id)
        SectionHeader(lane: lane, section: sections.first { $0.recordID == lane.id }, isFirst: lane.id == sections.first?.recordID,
                      isLast: lane.id == sections.last?.recordID, isCollapsed: isCollapsed, drag: drag,
                      toggle: { toggle(lane.id) }, drop: { drop(BoardSpot(section: lane.id), nil) })
            .frame(width: max(width - 2 * Self.margin, 0), alignment: .leading)
            .modifier(StaysInView(scroll: sideways, limit: contentWidth - width))
        if !isCollapsed {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(lane.columns) { cell in
                    SectionCell(column: cell, spot: BoardSpot(column: cell.key, section: lane.id), data: data, drag: drag, selected: selected,
                                composing: $composing, geometry: geometry, position: $vertical, open: open,
                                drop: drop, hover: { hover(cell.key) }, move: { move($0, $1, cell) })
                        .frame(width: columnWidth)
                }
            }
            // All as tall as the tallest, so there is room to drop on in each.
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
        }
    }
}

/// Moves a view along with the sideways scrolling, so it stays where it is.
private struct StaysInView: ViewModifier {
    let scroll: SidewaysScroll
    let limit: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: min(scroll.x, max(limit, 0)))
    }
}

/// On the iPhone the board rests on a column, and a swipe goes one column.
private struct ColumnSnapping: ScrollTargetBehavior {
    /// Nil scrolls freely.
    let step: CGFloat?

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard let step, step > 0, context.axes.contains(.horizontal) else { return }
        let start = (context.originalTarget.rect.minX / step).rounded()
        let end = min(max((target.rect.minX / step).rounded(), start - 1), start + 1)
        target.rect.origin.x = min(end * step, max(context.contentSize.width - context.containerSize.width, 0))
    }
}

/// A section's name with the button that folds it, and its menu. A card dropped on it moves into the section.
private struct SectionHeader: View {
    let lane: BoardLane
    /// Nil is "Other".
    let section: BoardSectionItem?
    let isFirst: Bool
    let isLast: Bool
    let isCollapsed: Bool
    let drag: BoardDrag
    let toggle: () -> Void
    let drop: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @State private var isRenaming = false
    @State private var name = ""
    @FocusState private var isNameFocused: Bool

    private var title: String {
        guard let section else { return String(localized: "Other") }
        return section.name.orUntitled(String(localized: "Untitled Section"))
    }

    var body: some View {
        let isTarget = drag.isActive && drag.target == BoardSpot(section: lane.id)
        let shape = RoundedRectangle(cornerRadius: 8)
        HStack(spacing: 6) {
            if isRenaming {
                chevron
                TextField("Section name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .focused($isNameFocused)
                    .onSubmit(rename)
                    .onKeyPress(.escape) {
                        isRenaming = false
                        return .handled
                    }
            } else {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        chevron
                        Text(title).fontWeight(.semibold).lineLimit(1)
                        Text(lane.count, format: .number)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
                if section != nil {
                    Menu { menu } label: {
                        // The dots alone are too thin to hit.
                        Label("Section Options", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                            .frame(width: 28, height: 22)
                            .contentShape(Rectangle())
                    }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            Rectangle().fill(.separator).frame(height: 1)
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(isTarget ? model.appearance.accentColor.opacity(0.18) : .clear, in: shape)
        .contentShape(shape)
        .contextMenu { if section != nil { menu } }
        .onDrop(of: [.plainText], delegate: HeaderDrop(spot: BoardSpot(section: lane.id), drag: drag, drop: drop))
        .onChange(of: isNameFocused) { _, focused in
            shell.isComposing = focused
            if !focused && isRenaming { rename() }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .imageScale(.small)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            .frame(width: 14)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var menu: some View {
        if let section {
            let id = section.recordID
            Button("Rename", systemImage: "pencil") {
                name = section.name
                isRenaming = true
                // After the menu has closed and the field is there.
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    isNameFocused = true
                }
            }
            Button("Move Up", systemImage: "arrow.up") { reorder(id, by: -1) }.disabled(isFirst)
            Button("Move Down", systemImage: "arrow.down") { reorder(id, by: 1) }.disabled(isLast)
            Divider()
            Button("Delete Section", systemImage: "trash", role: .destructive) {
                withAnimation(.snappy(duration: 0.25)) { model.deleteSection(id, undoManager: undoManager) }
            }
        }
    }

    private func reorder(_ id: String, by step: Int) {
        withAnimation(.snappy(duration: 0.25)) { model.perform { try model.store.moveSection(id: id, by: step) } }
    }

    private func rename() {
        guard isRenaming, let section else { return }
        isRenaming = false
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty { model.update(BoardSection.self, id: section.recordID) { $0.name = new } }
    }
}

/// One column's part of a section.
private struct SectionCell: View {
    let column: BoardColumn
    let spot: BoardSpot
    let data: TodoScreenData
    let drag: BoardDrag
    let selected: String?
    @Binding var composing: BoardSpot?
    let geometry: SectionsGeometry
    @Binding var position: ScrollPosition
    let open: (String) -> Void
    let drop: (BoardSpot, BoardColumn?) -> Void
    let hover: () -> Void
    let move: (String, Int) -> Void

    @Environment(AppModel.self) private var model
    @State private var limit = 30
    /// Its top, measured from the top of what is visible of the sections.
    @State private var top: CGFloat = 0

    var body: some View {
        let isTarget = drag.target == spot
        let shape = RoundedRectangle(cornerRadius: 14)
        VStack(spacing: 0) {
            BoardCell(column: column, spot: spot, data: data, drag: drag, selected: selected, limit: $limit,
                      composing: $composing, open: open, move: move, showsEmptyText: false)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .top)
        .background(isTarget ? model.appearance.accentColor.opacity(0.08) : model.appearance.surfaces.lane, in: shape)
        .overlay(shape.strokeBorder(isTarget ? model.appearance.accentColor.opacity(0.5) : .clear, lineWidth: 1.5))
        .contentShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(sectionsSpace)).minY } action: { top = $0 }
        .onDrop(of: [.plainText], delegate: CellDrop(column: column, spot: spot, data: data, drag: drag, geometry: geometry,
                                                     position: $position, shown: Array(column.todos.prefix(limit)), top: top,
                                                     drop: { drop(spot, column) }, hover: hover))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(column.key.title(projects: data.projectTitles)), ^[\(column.todos.count) todo](inflect: true)"))
    }
}

/// Finds the place under the pointer, and scrolls the sections when it is near their top or bottom.
private struct CellDrop: DropDelegate {
    let column: BoardColumn
    let spot: BoardSpot
    let data: TodoScreenData
    let drag: BoardDrag
    let geometry: SectionsGeometry
    @Binding var position: ScrollPosition
    let shown: [TodoItem]
    let top: CGFloat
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
        scrollIfNeeded(top + info.location.y)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        geometry.scrolling?.cancel()
        drag.leave(spot)
    }

    func performDrop(info: DropInfo) -> Bool {
        geometry.scrolling?.cancel()
        guard drag.id != nil else { return false }
        drop()
        return true
    }

    private func update(_ y: CGFloat) {
        drag.hover(spot, at: drag.index(at: y, from: 8, in: column, shown: shown, spot: spot, isManual: data.isManual))
    }

    /// - Parameter y: the pointer, from the top of what is visible.
    private func scrollIfNeeded(_ y: CGFloat) {
        geometry.scrolling?.cancel()
        let edge: CGFloat = 44
        let step: CGFloat = y < edge ? -6 : y > geometry.height - edge ? 6 : 0
        guard step != 0, geometry.contentHeight > geometry.height else { return }
        geometry.scrolling = Task { @MainActor in
            while !Task.isCancelled {
                let end = geometry.contentHeight - geometry.height
                let next = min(max(geometry.offset + step, 0), max(end, 0))
                guard next != geometry.offset else { return }
                position.scrollTo(y: next)
                geometry.offset = next
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

private struct HeaderDrop: DropDelegate {
    let spot: BoardSpot
    let drag: BoardDrag
    let drop: () -> Void

    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }
    func dropEntered(info: DropInfo) { drag.hover(spot, at: nil) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { drag.leave(spot) }
    func performDrop(info: DropInfo) -> Bool {
        guard drag.id != nil else { return false }
        drop()
        return true
    }
}

/// "Add Section" under the board, which turns into a field for its name.
struct BoardSectionAdder: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var isAdding = false
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isAdding {
                TextField("Section name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
                Button("Cancel", role: .cancel, action: close).buttonStyle(.borderless)
            } else {
                Button("Add Section", systemImage: "plus") {
                    isAdding = true
                    Task { isFocused = true }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Add a horizontal section to every board")
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 22)
        .padding(.bottom, 10)
        .onChange(of: isFocused) { _, focused in
            shell.isComposing = focused
            // Clicking elsewhere closes an empty field.
            if !focused && name.isEmpty { isAdding = false }
        }
        .onDisappear { if isAdding { shell.isComposing = false } }
    }

    private func add() {
        model.perform { try model.store.addSection(named: name) }
        close()
    }

    private func close() {
        name = ""
        isAdding = false
    }
}
