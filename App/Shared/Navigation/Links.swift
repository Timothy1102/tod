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

/// A list whose rows are `ItemLink`s: bound to the highlighted or open record on Mac.
struct ItemList<Content: View>: View {
    @Environment(ShellState.self) private var shell
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(macOS)
        @Bindable var shell = shell
        List(selection: $shell.listSelection, content: content)
            .modifier(OnCanvas())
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
