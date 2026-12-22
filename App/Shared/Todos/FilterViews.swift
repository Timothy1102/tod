import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

extension TodoFilter.Dates {
    var label: LocalizedStringKey {
        switch self {
        case .any: "Any Date"
        case .overdue: "Overdue"
        case .today: "Today or Earlier"
        case .next7Days: "Next 7 Days"
        case .next30Days: "Next 30 Days"
        case .none: "No Date"
        }
    }
}

extension FilterSort {
    var label: LocalizedStringKey {
        switch self {
        case .manual: "Manual"
        case .date: "Date"
        case .priority: "Priority"
        case .title: "Title"
        case .created: "Date Created"
        }
    }
}

extension AppModel {
    func saveFilter(_ filter: SavedFilter) {
        perform { try store.save(filter) }
    }

    /// An unsaved filter at the end of the list, for the editor.
    func newFilter(_ criteria: TodoFilter = TodoFilter()) -> SavedFilter {
        SavedFilter(name: "", filter: criteria, order: (try? store.orderAfterLast(FilterItem.self, key: \.order)) ?? FractionalIndex.first)
    }

    func duplicateFilter(_ filter: SavedFilter) {
        var copy = newFilter(filter.filter)
        copy.name = String(localized: "\(filter.name) copy")
        copy.sort = filter.sort
        saveFilter(copy)
    }
}

extension PromptState {
    func newFilter(_ model: AppModel, _ criteria: TodoFilter = TodoFilter()) {
        filter = FilterDraft(filter: model.newFilter(criteria), isNew: true)
    }

    func editFilter(_ saved: SavedFilter) {
        filter = FilterDraft(filter: saved, isNew: false)
    }

    func deleteFilter(_ saved: SavedFilter, _ model: AppModel, _ shell: ShellState) {
        confirm = ConfirmPrompt(
            title: String(localized: "Delete “\(saved.name.orUntitled(String(localized: "Untitled Filter")))”?"),
            message: String(localized: "Only the filter is deleted. The todos it shows stay.")
        ) {
            if shell.selection == .filter(saved.id) { shell.selection = .smart(.anytime) }
            model.perform { try model.store.trash(SavedFilter.self, id: saved.id) }
        }
    }
}

/// A filter being made or changed in the editor sheet.
struct FilterDraft: Identifiable {
    var filter: SavedFilter
    var isNew: Bool
    var id: String { filter.id }
}

/// Name, criteria and order of a saved filter, with a live count of what it shows.
struct FilterEditor: View {
    @State private var draft: SavedFilter
    private let isNew: Bool
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil }) private var todos: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<AreaItem> { $0.deletedAt == nil }) private var areas: [AreaItem]
    @FocusState private var nameFocused: Bool

    init(_ draft: FilterDraft) {
        _draft = State(initialValue: draft.filter)
        isNew = draft.isNew
    }

    var body: some View {
        NavigationStack {
            CardForm {
                Section {
                    TextField("Name", text: $draft.name)
                        .focused($nameFocused)
                }
                Section("Tags") {
                    TagsField(tags: draft.filter.tags, suggestions: model.stats.tags.map(\.name)) { draft.filter.tags = $0 }
                    if draft.filter.tags.count > 1 {
                        Picker("Show todos with", selection: $draft.filter.matchesAllTags) {
                            Text("Any of the tags").tag(false)
                            Text("All the tags").tag(true)
                        }
                    }
                }
                Section {
                    Picker("Date", selection: $draft.filter.dates) {
                        ForEach(TodoFilter.Dates.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    choices("Priority", summary: prioritySummary) {
                        ForEach(Priority.allCases.reversed(), id: \.self) { p in
                            Toggle(isOn: member(p, of: \.priorities)) { Text(p.label) }
                        }
                    }
                    if !projects.isEmpty || !draft.filter.projects.isEmpty {
                        choices("Projects", summary: summary(projects.filter { draft.filter.projects.contains($0.recordID) }.map(\.title))) {
                            ForEach(projects.filter { $0.isOpen || draft.filter.projects.contains($0.recordID) }.sortedByOrder()) { p in
                                Toggle(p.title.orUntitled(String(localized: "Untitled Project")), isOn: member(p.recordID, of: \.projects))
                            }
                        }
                    }
                    if !areas.isEmpty || !draft.filter.areas.isEmpty {
                        choices("Areas", summary: summary(areas.filter { draft.filter.areas.contains($0.recordID) }.map(\.name))) {
                            ForEach(areas.sortedByOrder()) { a in
                                Toggle(a.name.orUntitled(String(localized: "Untitled Area")), isOn: member(a.recordID, of: \.areas))
                            }
                        }
                    }
                    Toggle("Include completed todos", isOn: $draft.filter.includesCompleted)
                }
                Section {
                    Picker("Sort by", selection: $draft.sort) {
                        ForEach(FilterSort.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: {
                    let count = draft.apply(to: todos, projects: projects, today: .today()).count
                    Text("Shows \(count) todos now.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Filter" : "Edit Filter")
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Create" : "Save", action: save)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(width: 440, height: 520)
        #endif
        .onAppear { if draft.name.isEmpty { nameFocused = true } }
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        model.saveFilter(draft)
        dismiss()
        #if os(macOS)
        if isNew { shell.show(.filter(draft.id)) }
        #endif
    }

    /// A row whose menu ticks any number of values.
    private func choices(_ title: LocalizedStringKey, summary: String, @ViewBuilder _ items: () -> some View) -> some View {
        LabeledContent(title) {
            Menu(summary, content: items)
                #if os(iOS)
                // Stays open, to tick several. (Mac menus always close.)
                .menuActionDismissBehavior(.disabled)
                #endif
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func member(_ p: Priority, of path: WritableKeyPath<TodoFilter, Set<Priority>>) -> Binding<Bool> {
        Binding(
            get: { draft.filter[keyPath: path].contains(p) },
            set: { if $0 { draft.filter[keyPath: path].insert(p) } else { draft.filter[keyPath: path].remove(p) } }
        )
    }

    private func member(_ id: String, of path: WritableKeyPath<TodoFilter, [String]>) -> Binding<Bool> {
        Binding(
            get: { draft.filter[keyPath: path].contains(id) },
            set: { on in
                draft.filter[keyPath: path].removeAll { $0 == id }
                if on { draft.filter[keyPath: path].append(id) }
            }
        )
    }

    private var prioritySummary: String {
        summary(draft.filter.priorities.sorted().reversed().map(\.title))
    }

    private func summary(_ names: [String]) -> String {
        names.isEmpty ? String(localized: "Any") : names.map { $0.orUntitled() }.formatted(.list(type: .or, width: .narrow))
    }
}
