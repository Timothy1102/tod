import SwiftUI

/// A row that opens a list: a selectable row in the Mac sidebar, a navigation link on iPhone.
struct ListLink<Label: View>: View {
    let selection: ListSelection
    @ViewBuilder let label: () -> Label

    var body: some View {
        #if os(macOS)
        label().tag(selection)
        #else
        NavigationLink(value: Route.list(selection), label: label)
        #endif
    }
}

/// A row that opens a note or todo: a selectable row on the Mac (where a click on a todo also opens it, see `TodoRow`).
/// On iPhone a note is pushed and a todo opens in a sheet.
struct ItemLink<Label: View>: View {
    let item: DetailItem
    @ViewBuilder let label: () -> Label
    @Environment(ShellState.self) private var shell

    var body: some View {
        #if os(macOS)
        label().tag(item)
        #else
        switch item {
        case .note:
            NavigationLink(value: Route.item(item), label: label)
        case .todo:
            label()
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { shell.open(item) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { shell.open(item) }
        }
        #endif
    }
}

/// A list whose rows are `ItemLink`s. On the Mac it is bound to the highlighted or open records: Return opens a todo,
/// Delete deletes what is highlighted, and with several rows chosen a bar at the bottom changes them all.
struct ItemList<Content: View>: View {
    /// The rows in their order, so that the next one is highlighted after a delete.
    var order: [DetailItem] = []
    @Environment(ShellState.self) private var shell
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @ViewBuilder let content: () -> Content
    #if os(macOS)
    @State private var width: CGFloat = 0
    private static var maxWidth: CGFloat { 900 }
    #endif

    var body: some View {
        #if os(macOS)
        @Bindable var shell = shell
        List(selection: $shell.listSelection, content: content)
            // In a wide window the rows stay together in the middle, instead of a title at one end and its icons at the other.
            .safeAreaPadding(.horizontal, max((width - Self.maxWidth) / 2, 0))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .modifier(OnCanvas())
            .onKeyPress(.return) {
                guard !NSApp.isTyping, shell.chosen.isEmpty, let id = shell.currentTodo, shell.openItem != .todo(id) else { return .ignored }
                shell.open(.todo(id))
                return .handled
            }
            .onKeyPress(.escape) {
                guard !shell.chosen.isEmpty else { return .ignored }
                shell.clearChosen()
                return .handled
            }
            .onDeleteCommand(perform: shell.targets.isEmpty ? nil : {
                let items = shell.targets
                shell.close(items, in: order)
                model.trash(items, undoManager: undoManager)
            })
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !shell.chosen.isEmpty { SelectionBar() }
            }
            .animation(.snappy(duration: 0.2), value: shell.chosen.isEmpty)
            .onChange(of: order) { shell.keepChosen(in: order) }
        #else
        CardList(content: content)
        #endif
    }
}

/// Destinations for the iPhone navigation stacks.
struct RouteDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Route.self) { route in
            switch route {
            case .list(let selection): ContentListView(selection: selection)
            case .item(.note(let id)): NoteEditorView(noteID: id)
            case .item(.todo(let id)): TodoDetailView(todoID: id)
            case .deleted(let path): DeletedItemView(path: path)
            }
        }
    }
}

/// Drag payloads for moving notes into folders, todos into projects and projects into areas.
enum DragPayload {
    static func note(_ id: String) -> String { "notebook-note:\(id)" }
    static func todo(_ id: String) -> String { "notebook-todo:\(id)" }

    /// A deadline in the calendar. The lists in the sidebar don't take it: they would change the start date.
    static func deadline(_ id: String) -> String { "notebook-deadline:\(id)" }
    static func project(_ id: String) -> String { "notebook-project:\(id)" }

    static func projectIDs(_ items: [String]) -> [String] { items.compactMap { $0.hasPrefix("notebook-project:") ? String($0.dropFirst(17)) : nil } }
    static func noteIDs(_ items: [String]) -> [String] { items.compactMap { $0.split(separator: ":", maxSplits: 1).first == "notebook-note" ? String($0.dropFirst(14)) : nil } }
    static func todoIDs(_ items: [String]) -> [String] { items.compactMap { $0.split(separator: ":", maxSplits: 1).first == "notebook-todo" ? String($0.dropFirst(14)) : nil } }
}
