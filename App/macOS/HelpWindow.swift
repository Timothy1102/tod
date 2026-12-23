import SwiftUI

/// Help ▸ Keyboard Shortcuts and Quick Add (⌘/): what the app understands and which keys it knows, on one page.
struct HelpWindow: View {
    static let id = "help"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    title("Quick Add")
                    Text("Type these anywhere in a new todo. What is understood turns into a chip; click its × to keep the words in the title.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    grid(Self.syntax)
                }
                HStack(alignment: .top, spacing: 36) {
                    VStack(alignment: .leading, spacing: 22) {
                        section("Everywhere", Self.everywhere)
                        section("Lists", Self.lists)
                        section("Quick Capture and Menu Bar", Self.capture)
                    }
                    VStack(alignment: .leading, spacing: 22) {
                        section("Todos", Self.todos)
                        section("Notes", Self.notes)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 720, height: 640)
        .textSelection(.enabled)
    }

    private typealias Row = (key: LocalizedStringKey, text: LocalizedStringKey)

    private static let syntax: [Row] = [
        ("tomorrow 5pm · fri · 12 mar · in 3 days", "When to do it. With a time it also reminds you."),
        ("due fri · by 12 mar", "The deadline"),
        ("every mon · every 2 weeks · daily", "Repeat"),
        ("!high · !medium · !low", "Priority"),
        ("#tag · @project", "Tags and project"),
        ("someday", "Not now, but don’t forget"),
    ]
    private static let everywhere: [Row] = [
        ("⌘K", "Command palette: open or do anything"), ("⌘N", "New note"), ("⇧⌘N", "New todo"), ("⇧⌘D", "Today’s note"),
        ("⌘F", "Find in the note, or search everything"), ("⌥⌘F", "Search everything"), ("⌘Z", "Undo, also a delete"), ("⌘,", "Settings"),
        ("⌘1 – ⌘6", "Inbox to Logbook"), ("⌘0", "All Notes"), ("⌃⌘1 – ⌃⌘3", "Show as list, board or calendar"),
    ]
    private static let lists: [Row] = [
        ("↑ ↓", "Go through the list"), ("↩", "Open"), ("⌫", "Delete"), ("⇧ or ⌘ and click", "Choose several"),
        ("⌘A", "Choose all"), ("⌥ and an arrow", "Move a card on a board"),
    ]
    private static let todos: [Row] = [
        ("⌘↩", "Complete"), ("⌥⌘P", "In progress"), ("⌘T", "Start today"), ("⌥⌘T", "Start tomorrow"), ("⌥⌘S", "Someday"),
        ("⌥⌘E", "Open"), ("⌘D", "Duplicate"), ("⌘⌫", "Delete"),
    ]
    private static let notes: [Row] = [
        ("⌥⌘1 – ⌥⌘3", "Title, heading, subheading"), ("⌥⌘0", "Body text"), ("⇧⌘L", "Checklist"), ("⇧⌘U", "Check or uncheck"),
        ("⇧⌘7 · ⇧⌘9", "Bulleted, numbered list"), ("⌘] · ⌘[", "Indent, outdent"), ("⌘B · ⌘I · ⌘U", "Bold, italic, underline"),
        ("⇧⌘H · ⌘E", "Highlight, code"), ("⇧⌘K", "Add a link"), ("[[", "Link to another note"), ("⌘ and click", "Open a link"),
        ("⌘G · ⇧⌘G", "Find next, previous"), ("⇧⌘E", "View only, or edit again"),
    ]
    private static let capture: [Row] = [
        ("⌃⌥N", "Quick capture over any app (change it in Settings)"), ("⌘1 · ⌘2", "Todo or note"), ("⇥", "To the description"),
        ("↩ · ⌘↩", "Add, add and open"),
    ]

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func section(_ name: LocalizedStringKey, _ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title(name)
            grid(rows)
        }
    }

    private func grid(_ rows: [Row]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    Text(rows[i].key).fontWeight(.medium).monospacedDigit().fixedSize()
                    Text(rows[i].text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
    }
}

/// In the Help menu.
struct HelpButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Keyboard Shortcuts and Quick Add") { openWindow(id: HelpWindow.id) }
            .keyboardShortcut("/")
    }
}
