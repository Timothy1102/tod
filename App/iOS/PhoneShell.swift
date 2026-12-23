import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The iPhone app: Today · Notes · Todos · Search, with a floating + for quick add.
struct PhoneShell: View {
    @State private var shell = ShellState()
    @State private var prompts = PromptState()

    var body: some View {
        TabView(selection: $shell.tab) {
            Tab("Today", systemImage: "star", value: PhoneTab.today) {
                NavigationStack(path: shell.path(.today)) {
                    TodoScreen(selection: .smart(.today), showsPinnedNotes: true)
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab("Notes", systemImage: "note.text", value: PhoneTab.notes) {
                NavigationStack(path: shell.path(.notes)) {
                    NotesHome()
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab("Todos", systemImage: "checklist", value: PhoneTab.todos) {
                NavigationStack(path: shell.path(.todos)) {
                    TodosHome()
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab(value: PhoneTab.search, role: .search) {
                NavigationStack(path: shell.path(.search)) {
                    SearchScreen()
                        .modifier(RouteDestinations())
                }
            }
        }
        .sheet(isPresented: $shell.isQuickAddPresented) {
            QuickAddSheet()
        }
        // One presenter for both todo sheets: sibling `.sheet`s on one view don't present reliably.
        .sheet(item: Binding(get: { TodoSheetKind(shell) }, set: { if $0 == nil { shell.todoSheet = nil; shell.scheduling = nil } })) { sheet in
            switch sheet {
            case .detail(let id): TodoSheet(todoID: id)
            case .schedule(let ids): ScheduleSheet(todoIDs: ids)
            }
        }
        .overlay(alignment: .bottom) {
            // Above the tab bar, and above the floating + on the first screens.
            ToastView().padding(.bottom, shell.paths[shell.tab]?.isEmpty == false ? 60 : 130)
        }
        .modifier(OpensRequestedItems())
        .modifier(AsksForNotePassword(shell: shell))
        .prompts(prompts)
        // Outside `prompts`: its filter editor uses the shell too.
        .environment(shell)
        .focusedSceneValue(\.shell, shell)
    }
}

/// The todo sheet being shown on iPhone, if any.
enum TodoSheetKind: Identifiable, Hashable {
    case detail(String)
    case schedule([String])

    @MainActor init?(_ shell: ShellState) {
        if let s = shell.scheduling { self = .schedule(s.todos) } else if let id = shell.todoSheet { self = .detail(id) } else { return nil }
    }

    var id: Self { self }
}

private struct HomeScreenChrome: ViewModifier {
    @Environment(ShellState.self) private var shell
    /// Scrolling down puts the + away, so it doesn't sit on the rows you are reading; scrolling up brings it back.
    @State private var isAddHidden = false

    func body(content: Content) -> some View {
        content
            // Room under the last row so the floating + never covers it.
            .contentMargins(.bottom, 88, for: .scrollContent)
            .environment(\.roomBelow, 88)
            .onScrollGeometryChange(for: ScrollSpot.self) { ScrollSpot($0) } action: { old, new in
                let isHidden = new.hidesAdd(after: old, isHidden: isAddHidden)
                if isHidden != isAddHidden { withAnimation(.snappy(duration: 0.25)) { isAddHidden = isHidden } }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SyncStatusView(compact: true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    shell.isQuickAddPresented = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .padding(20)
                .accessibilityLabel(Text("Add"))
                .scaleEffect(isAddHidden ? 0.6 : 1)
                .opacity(isAddHidden ? 0 : 1)
                .allowsHitTesting(!isAddHidden)
            }
    }
}

/// How far a list is scrolled, in steps large enough that a trembling finger doesn't count.
private struct ScrollSpot: Equatable {
    private let step: Int
    private let isAtTop: Bool
    /// The last rows have room below them, so the + is never in their way.
    private let isAtEnd: Bool

    init(_ scroll: ScrollGeometry) {
        step = Int((scroll.contentOffset.y / 24).rounded(.down))
        // Stays at about zero while the large title shrinks, and is negative when pulled down.
        isAtTop = scroll.contentOffset.y + scroll.contentInsets.top < 4
        isAtEnd = scroll.visibleRect.maxY >= scroll.contentSize.height + scroll.contentInsets.bottom - 24
    }

    func hidesAdd(after old: ScrollSpot, isHidden: Bool) -> Bool {
        if isAtTop || isAtEnd { return false }
        return step == old.step ? isHidden : step > old.step
    }
}

extension View {
    /// Sync indicator and the floating + on each tab's first screen.
    func homeScreenChrome() -> some View { modifier(HomeScreenChrome()) }
}

struct NotesHome: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        CardList {
            LibrarySections(parts: [.notes, .tags, .trash])
        }
        .navigationTitle("Notes")
    }
}

struct TodosHome: View {
    var body: some View {
        CardList {
            LibrarySections(parts: [.smartLists, .projects, .filters, .tags])
        }
        .navigationTitle("Todos")
    }
}

struct SearchScreen: View {
    @Environment(ShellState.self) private var shell
    @Environment(AppModel.self) private var model
    @FocusState private var isSearching: Bool

    var body: some View {
        @Bindable var shell = shell
        let text = shell.searchText
        Group {
            if SearchQuery(text).isEmpty {
                tips
            } else {
                SearchResults(text: text)
            }
        }
        .navigationTitle("Search")
        // Always there, not only once the list is pulled down.
        .searchable(text: $shell.searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Notes and todos")
        .searchFocused($isSearching)
        .onChange(of: shell.tab, initial: true) { _, tab in
            guard tab == .search, shell.paths[.search]?.isEmpty != false else { return }
            // Once the tab is there.
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                if shell.tab == .search { isSearching = true }
            }
        }
    }

    /// Before typing: how search works, and the tags to filter by.
    private var tips: some View {
        let tags = model.stats.tags
        return CardList {
            Section {
                Label("Every word you type has to appear, in any order.", systemImage: "text.magnifyingglass")
                Label("Put \u{201C}quotes\u{201D} around words that belong together.", systemImage: "quote.opening")
                Label("Type #tag to show only things with that tag.", systemImage: "number")
            } header: {
                Text("Search titles, note text, todo notes and comments")
            }
            .foregroundStyle(.secondary)
            .font(.subheadline)
            if !tags.isEmpty {
                Section("Tags") {
                    ForEach(tags) { tag in
                        Button {
                            shell.searchText = "#\(tag.name) "
                        } label: {
                            Label("#\(tag.name)", systemImage: "tag").badge(tag.notes + tag.todos)
                        }
                    }
                }
            }
        }
    }
}

/// Half-height sheet with the keyboard up: type, Return, done.
/// Todo text is parsed as you type (`tomorrow 5pm !high #tag @project`); recognised parts show as chips,
/// and one-tap chips below set the date, priority, project and a reminder by hand.
struct QuickAddSheet: View {
    enum Kind: Hashable { case todo, note }

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @State private var kind: Kind = .todo
    @State private var text = ""
    @State private var notes = ""
    @State private var ignoring: Set<String> = []
    /// Choices made with the chips; they win over the text.
    @State private var when: ScheduleChoice?
    @State private var priority: Priority?
    @State private var projectID: String??
    @State private var remind: ReminderRule?
    @State private var repeats: Recurrence?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(text)
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Kind", selection: $kind) {
                    Text("Todo").tag(Kind.todo)
                    Text("Note").tag(Kind.note)
                }
                .pickerStyle(.segmented)

                TextField(kind == .todo ? "What do you need to do?" : "Note title", text: $text)
                    .font(.title3)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { add(parse) }

                if kind == .todo {
                    TextField("Description", text: $notes, axis: .vertical)
                        .lineLimit(1...3)
                    if !parse.tokens.isEmpty {
                        QuickAddChips(result: parse) { ignoring.formUnion($0.map { $0.lowercased() }) }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { manualChips(parse) }
                    }
                    .scrollClipDisabled()
                }
                Text(hint).font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding()
            .animation(.snappy(duration: 0.15), value: parse.tokens.count)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add(parse) }.disabled(kind == .todo && text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(kind == .todo ? 350 : 230)])
        .onAppear {
            // In Notes you most likely want a note.
            if shell.tab == .notes { kind = .note }
            focused = true
        }
        .onChange(of: text) { if text.isEmpty { ignoring = [] } }
    }

    @ViewBuilder
    private func manualChips(_ parse: QuickAddResult) -> some View {
        if parse.start == nil && !parse.someday {
            Menu {
                WhenMenuItems(choose: { when = $0 })
            } label: {
                chip("calendar", whenText(parse), set: when != nil)
            }
        }
        if parse.priority == nil {
            Menu {
                Picker("Priority", selection: Binding(get: { priority ?? Priority.none }, set: { priority = $0 })) {
                    ForEach(Priority.allCases.reversed(), id: \.self) { Text($0.label).tag($0) }
                }
            } label: {
                let p = priority ?? Priority.none
                chip("exclamationmark", p == .none ? String(localized: "Priority") : p.title, set: p != .none)
            }
        }
        if parse.projectID == nil {
            Menu {
                Picker("Project", selection: Binding(get: { projectID ?? contextProject }, set: { projectID = .some($0) })) {
                    Text("None").tag(String?.none)
                    ForEach(projects.offered(with: contextProject)) { Text($0.displayTitle).tag(Optional($0.recordID)) }
                }
            } label: {
                let id = projectID ?? contextProject
                let title = projects.first { $0.recordID == id }?.title.orUntitled(String(localized: "Untitled Project"))
                chip("folder", title ?? String(localized: "Project"), set: title != nil)
            }
        }
        Menu {
            Button("In 1 Hour") { remind = .at(PlanDate(instant: .now.addingTimeInterval(3600))) }
            Button("This Evening") { remind = .at(PlanDate(.today(), time: LocalTime(hour: 18, minute: 0))) }
            Button("Tomorrow Morning") { remind = .at(PlanDate(LocalDate.today().adding(days: 1), time: AppConfig.defaultReminderTime)) }
            if remind != nil {
                Divider()
                Button("No Reminder", role: .destructive) { remind = nil }
            }
        } label: {
            chip("bell", remind?.label ?? String(localized: "Remind"), set: remind != nil)
        }
        if parse.recurrence == nil {
            Menu {
                RepeatMenuItems(current: repeats) { repeats = $0 }
            } label: {
                chip("repeat", repeats?.displayText ?? String(localized: "Repeat"), set: repeats != nil)
            }
        }
    }

    private func chip(_ symbol: String, _ text: String, set: Bool) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(set ? model.appearance.accentColor : Color.secondary)
            .background(set ? model.appearance.accentColor.opacity(0.14) : Color.secondary.opacity(0.12), in: Capsule())
    }

    private func whenText(_: QuickAddResult) -> String {
        switch when {
        case .day(let d)?: return PlanDate(d).displayText
        case .someday?: return String(localized: "Someday")
        case .clear?: return String(localized: "When")
        case nil: break
        }
        if context == .smart(.today) { return String(localized: "Today") }
        return String(localized: "When")
    }

    private var context: ListSelection {
        shell.visibleList ?? .smart(.inbox)
    }

    private var contextProject: String? {
        if case .project(let id) = context { id } else { nil }
    }

    private var hint: String {
        switch kind {
        case .todo:
            String(localized: "Try “tomorrow 5pm”, “every mon”, “due fri”, !high, #tag, @project.")
        case .note:
            String(localized: "Opens the new note so you can keep writing.")
        }
    }

    private func add(_ parse: QuickAddResult) {
        switch kind {
        case .todo:
            let id = model.createTodo(title: text, in: context, parse: parse, notes: notes, announces: true) { t in
                switch when {
                case .day(let day)?: t.start = PlanDate(day, time: t.start?.time); t.someday = false
                case .someday?: t.start = nil; t.someday = true
                case .clear?: t.start = nil; t.someday = false
                case nil: break
                }
                if let priority { t.priority = priority }
                if let projectID { t.project = projectID }
                if let remind, !t.reminders.contains(remind) { t.reminders.append(remind) }
                if let repeats { t.setRepeat(repeats) }
            }
            guard id != nil else { return }
            dismiss()
        case .note:
            let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = model.createNote(in: context, title: title) else { return }
            dismiss()
            shell.open(.note(id))
        }
    }
}
