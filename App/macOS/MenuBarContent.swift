import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// What the menu bar popup shows. It outlives the popup being closed, so it opens again as it was left.
@MainActor
@Observable
final class MenuBarState {
    enum Tab: String { case todos, notes }

    /// The popup's own selection and search, apart from the main window's.
    let shell = ShellState()
    private(set) var tab = Tab(rawValue: UserDefaults.standard.string(forKey: tabKey) ?? "") ?? .todos {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: Self.tabKey) }
    }
    /// The lists narrowed to one project and one folder.
    var project: String?
    var folder: String?
    /// Bumped to put the cursor in the search field.
    var focusSearch = 0
    /// Bumped each time the popup opens: "today" may have changed since.
    private(set) var opened = 0
    /// The todos as a list or as a board.
    private(set) var layout = TodoViewOptions.Layout(rawValue: UserDefaults.standard.string(forKey: layoutKey) ?? "") ?? .list {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: Self.layoutKey) }
    }
    static let layouts: [TodoViewOptions.Layout] = [.list, .board]
    /// What fits side by side at the popup's width.
    var room = Room.listAndDetails

    enum Room: Int {
        case onePane, listAndDetails, boardAndDetails

        init(width: CGFloat) {
            self = width < 620 ? .onePane : width < MenuBarContent.boardWidth + MenuBarContent.detailWidth ? .listAndDetails : .boardAndDetails
        }
    }

    /// Search results are a list in either layout.
    var showsBoard: Bool { tab == .todos && layout == .board && SearchQuery(shell.searchText).isEmpty }

    /// Too narrow for two panes: the details cover the list or board.
    var isNarrow: Bool { isNarrow(in: room) }

    func isNarrow(in room: Room) -> Bool { room.rawValue < (showsBoard ? Room.boardAndDetails : .listAndDetails).rawValue }

    /// What was open in the other tab.
    @ObservationIgnored private var remembered: [Tab: DetailItem] = [:]
    private static let tabKey = "menuBar.tab"
    private static let layoutKey = "menuBar.layout"

    func willShow() {
        opened += 1
        // Ready to type a todo, unless something is open. A board has no field until you ask for one.
        if tab == .todos, layout == .list, shell.detail == nil, shell.searchText.isEmpty { focusNewTodo() }
    }

    func show(_ new: Tab) {
        shell.searchText = ""
        guard new != tab else {
            if isNarrow { shell.detail = nil }
            return
        }
        remembered[tab] = shell.detail
        tab = new
        // Where only one pane fits, a tab shows its list.
        shell.detail = isNarrow ? nil : remembered[new]
    }

    func show(_ new: TodoViewOptions.Layout) {
        show(.todos)
        guard new != layout, Self.layouts.contains(new) else { return }
        layout = new
        // An open todo would hide the board that was asked for.
        if isNarrow { shell.detail = nil }
    }

    /// Something was opened from a link, a search or the other list: its tab comes along.
    func follow(from old: DetailItem?, to new: DetailItem?) {
        guard let new, new.tab != tab else { return }
        remembered[tab] = old?.tab == tab ? old : nil
        tab = new.tab
    }

    func newNote(_ model: AppModel) {
        guard model.hasFolder else { return }
        show(.notes)
        if let id = model.createNote(in: folder.map { .folder($0) } ?? .allNotes) { shell.detail = .note(id) }
    }

    func newTodo() {
        show(.todos)
        if isNarrow { shell.detail = nil }
        focusNewTodo()
    }

    /// Escape: leaves the search, then the details if they take room from the list or board.
    /// False when there is nothing to leave.
    func goBack() -> Bool {
        if !shell.searchText.isEmpty {
            shell.searchText = ""
        } else if isNarrow || showsBoard, shell.detail != nil {
            shell.detail = nil
        } else {
            return false
        }
        return true
    }

    private func focusNewTodo() {
        // The list may only be appearing now.
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            shell.focusNewTodo += 1
        }
    }
}

extension DetailItem {
    fileprivate var tab: MenuBarState.Tab {
        switch self {
        case .note: .notes
        case .todo: .todos
        }
    }
}

/// The menu bar popup: every todo and every note, each with its details beside the list.
struct MenuBarContent: View {
    @Bindable var state: MenuBarState
    let openMainWindow: () -> Void
    let openSettings: () -> Void
    @Environment(AppModel.self) private var model
    @AppStorage("menuBar.listWidth") private var savedListWidth = 300.0
    @AppStorage("menuBar.boardDetailWidth") private var savedDetailWidth = 360.0
    @FocusState private var searching: Bool

    /// The least that shows three columns, and the least for the details.
    nonisolated static let boardWidth: CGFloat = 660
    nonisolated static let detailWidth: CGFloat = 340

    var body: some View {
        VStack(spacing: 0) {
            if model.hasFolder {
                header
                Divider()
                GeometryReader { geo in panes(width: geo.size.width) }
                    .onGeometryChange(for: MenuBarState.Room.self) { .init(width: $0.size.width) } action: { state.room = $0 }
                    .overlay(alignment: .bottom) { toasts }
                if let error = model.errorMessage { errorBar(error) }
            } else {
                ContentUnavailableView {
                    Label("No folder yet", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Open Tod and choose your sync folder to start.")
                }
                .frame(maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.appearance.surfaces.canvas)
        .environment(state.shell)
        .onChange(of: state.shell.detail) { state.follow(from: $0, to: $1) }
        // A project found by the search.
        .onChange(of: state.shell.selection) { _, list in
            guard case .project(let id) = list else { return }
            state.shell.selection = nil
            state.show(.todos)
            state.project = id
        }
        .onChange(of: state.focusSearch) { searching = true }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if state.isNarrow || state.showsBoard, state.shell.detail != nil {
                Button("Back", systemImage: "chevron.left") { state.shell.detail = nil }
                    .help(state.showsBoard ? "Back to the whole board (Esc)" : "Back to the list (Esc)")
            }
            Picker("Show", selection: Binding(get: { state.tab }, set: { state.show($0) })) {
                Text("Todos").tag(MenuBarState.Tab.todos)
                Text("Notes").tag(MenuBarState.Tab.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Todos (⌘1), Notes (⌘2)")
            if state.tab == .todos {
                Picker("Layout", selection: Binding(get: { state.layout }, set: { state.show($0) })) {
                    ForEach(MenuBarState.layouts, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("List (⌃⌘1), Board (⌃⌘2)")
            }
            searchField
            MenuBarListOptions(state: state)
            Button("New Note", systemImage: "square.and.pencil") { state.newNote(model) }
                .help("New note (⌘N)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var searchField: some View {
        @Bindable var shell = state.shell
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search notes and todos", text: $shell.searchText)
                .textFieldStyle(.plain)
                .focused($searching)
            if !shell.searchText.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { shell.searchText = "" }
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        .help("Search (⌘F)")
    }

    // MARK: List and details

    /// Both panes keep their identity in either arrangement, so resizing never closes the note being written.
    private func panes(width: CGFloat) -> some View {
        let narrow = state.isNarrow(in: .init(width: width))
        let isOpen = state.shell.detail != nil
        // A board has the whole width until something is opened.
        let listWidth = narrow || (state.showsBoard && !isOpen) ? width
            : state.showsBoard ? min(max(width - savedDetailWidth, Self.boardWidth), width - Self.detailWidth)
            : min(max(savedListWidth, 220), width - Self.detailWidth)
        let showsDetail = isOpen || !(narrow || state.showsBoard)
        return ZStack(alignment: .topLeading) {
            list
                .frame(width: listWidth)
                .accessibilityHidden(narrow && showsDetail)
            detail
                .frame(width: listWidth < width ? width - listWidth : narrow ? width : Self.detailWidth)
                .background(model.appearance.surfaces.page)
                .overlay(alignment: .leading) { if !narrow { divider(width) } }
                .offset(x: narrow ? 0 : listWidth)
                .opacity(showsDetail ? 1 : 0)
                .allowsHitTesting(showsDetail)
                .accessibilityHidden(!showsDetail)
        }
    }

    /// Drag it to share the width differently.
    private func divider(_ width: CGFloat) -> some View {
        Rectangle()
            .fill(.separator)
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                        if state.showsBoard {
                            savedDetailWidth = max(width - drag.location.x, Self.detailWidth)
                        } else {
                            savedListWidth = max(drag.location.x, 220)
                        }
                    })
            }
    }

    @ViewBuilder private var list: some View {
        if !SearchQuery(state.shell.searchText).isEmpty {
            SearchResults(text: state.shell.searchText)
                .menuBarList()
        } else {
            VStack(spacing: 0) {
                MenuBarScopeBar(state: state)
                switch state.tab {
                case .todos where state.layout == .board:
                    MenuBarBoard(state: state)
                case .todos:
                    MenuBarTodoList(state: state)
                        .menuBarList()
                case .notes:
                    NoteListContent(selection: state.folder.map { .folder($0) } ?? .allNotes)
                        .menuBarList()
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch state.shell.detail {
        case .note(let id): NoteEditorView(noteID: id, showsActionBar: true).id(id)
        case .todo(let id): TodoDetailView(todoID: id, isCompact: true).scrollContentBackground(.hidden).id(id)
        case nil:
            Group {
                switch state.tab {
                case .todos: ContentUnavailableView("No Todo Selected", systemImage: "checklist", description: Text("Choose a todo to see its details."))
                case .notes: ContentUnavailableView("No Note Selected", systemImage: "note.text", description: Text("Choose a note to read or edit it, or press ⌘N for a new one."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Messages

    private var toasts: some View {
        ZStack {
            if let toast = model.deletionToast {
                HStack(spacing: 12) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Deleted “\(toast.title)”").lineLimit(1)
                    Button("Undo") {
                        model.undoDeletion(toast)
                        state.shell.detail = toast.item
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: Capsule())
                .padding(12)
                .transition(.opacity)
            } else {
                CompletionToastView()
            }
        }
        .animation(.snappy(duration: 0.2), value: model.deletionToast)
    }

    /// The main window shows errors as alerts; it may not be open.
    private func errorBar(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.callout).lineLimit(3)
            Spacer(minLength: 0)
            Button("Dismiss", systemImage: "xmark") { model.errorMessage = nil }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            SyncStatusView()
                .menuStyle(.button)
            Spacer()
            Button("Open Tod", systemImage: "macwindow", action: openMainWindow)
                .labelStyle(.titleAndIcon)
                .help("Continue in the main window (⌘O)")
            Menu("More", systemImage: "gearshape") {
                Button("Settings…", action: openSettings)
                Divider()
                Button("Quit Tod") { NSApp.terminate(nil) }
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

extension View {
    /// The popup's lists sit on its background, with rows closer together than in the main window.
    fileprivate func menuBarList() -> some View {
        listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 24)
    }
}

/// The slim bar over a note or todo in the popup, which has no toolbar: a line about it, then its actions.
struct DetailActionBar<Info: View, Actions: View>: View {
    @ViewBuilder let info: () -> Info
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            info()
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 10, content: actions)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.top, 8)
    }
}
