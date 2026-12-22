import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

extension SmartList {
    var title: LocalizedStringKey {
        switch self {
        case .inbox: "Inbox"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .anytime: "Anytime"
        case .someday: "Someday"
        case .logbook: "Logbook"
        }
    }

    var titleText: String {
        switch self {
        case .inbox: String(localized: "Inbox")
        case .today: String(localized: "Today")
        case .upcoming: String(localized: "Upcoming")
        case .anytime: String(localized: "Anytime")
        case .someday: String(localized: "Someday")
        case .logbook: String(localized: "Logbook")
        }
    }

    var systemImage: String {
        switch self {
        case .inbox: "tray"
        case .today: "star"
        case .upcoming: "calendar"
        case .anytime: "square.stack"
        case .someday: "moon.zzz"
        case .logbook: "checkmark.circle"
        }
    }

    /// Nil is the app's accent colour.
    var tint: Color? {
        switch self {
        case .inbox: nil
        case .today: .yellow
        case .upcoming: .red
        case .anytime: .teal
        case .someday: .indigo
        case .logbook: .green
        }
    }
}

/// Which groups of rows a sidebar or home screen shows.
struct LibraryParts: OptionSet {
    let rawValue: Int
    static let smartLists = LibraryParts(rawValue: 1 << 0)
    static let notes = LibraryParts(rawValue: 1 << 1)
    static let projects = LibraryParts(rawValue: 1 << 2)
    static let tags = LibraryParts(rawValue: 1 << 3)
    static let trash = LibraryParts(rawValue: 1 << 4)
    static let filters = LibraryParts(rawValue: 1 << 5)
    static let all: LibraryParts = [.smartLists, .notes, .projects, .filters, .tags, .trash]
}

/// The sidebar rows: smart lists, note folders, projects in their areas, saved filters, tags, Recently Deleted.
/// The Mac sidebar shows all of them; each iPhone home screen shows a subset.
struct LibrarySections: View {
    var parts: LibraryParts = .all

    @Environment(AppModel.self) private var model
    @Environment(PromptState.self) private var prompts
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil }) private var todos: [TodoItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }, sort: \FolderItem.order) private var folders: [FolderItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }, sort: \ProjectItem.order) private var allProjects: [ProjectItem]
    @Query(filter: #Predicate<AreaItem> { $0.deletedAt == nil }) private var areas: [AreaItem]
    @Query(filter: #Predicate<FilterItem> { $0.deletedAt == nil }) private var filters: [FilterItem]
    @State private var collapsed: Set<String> = []
    /// Mac: the sections folded away, by name.
    @AppStorage("sidebar.collapsed") private var foldedSections = ""
    @State private var showsAllTags = false
    @Environment(\.undoManager) private var undoManager

    /// Completed and archived ones are in the Logbook.
    private var projects: [ProjectItem] { allProjects.filter(\.isOpen) }

    var body: some View {
        if parts.contains(.smartLists) { smartLists }
        if parts.contains(.notes) { notesSection }
        if parts.contains(.projects) { projectsSection }
        if parts.contains(.filters) { filtersSection }
        if parts.contains(.tags) { tagsSection }
        if parts.contains(.trash) {
            Section {
                ListLink(selection: .trash) {
                    Label("Recently Deleted", systemImage: "trash")
                }
            }
        }
    }

    /// A titled section, which can be folded away in the Mac's sidebar.
    @ViewBuilder
    private func section(_ id: String, @ViewBuilder content: () -> some View, @ViewBuilder header: () -> some View) -> some View {
        #if os(macOS)
        let folded = Set(foldedSections.split(separator: ",").map(String.init))
        Section(isExpanded: Binding(get: { !folded.contains(id) }, set: { open in
            foldedSections = (open ? folded.subtracting([id]) : folded.union([id])).sorted().joined(separator: ",")
        }), content: content, header: header)
        #else
        Section(content: content, header: header)
        #endif
    }

    // MARK: Smart lists

    private var smartLists: some View {
        Section {
            let today = LocalDate.today()
            ForEach(SmartList.allCases) { list in
                ListLink(selection: .smart(list)) {
                    Label { Text(list.title) } icon: { Image(systemName: list.systemImage).modifier(ReadableOnSelection(style: list.tint ?? model.appearance.accentColor)) }
                        .badge(badge(list, today: today))
                }
                .dropDestination(for: String.self) { items, _ in
                    drop(todos: DragPayload.todoIDs(items), on: list)
                }
            }
        }
    }

    private func badge(_ list: SmartList, today: LocalDate) -> Int {
        switch list {
        case .inbox, .today: todos.lazy.filter { list.includes($0, today: today) }.count
        default: 0
        }
    }

    @discardableResult
    private func drop(todos ids: [String], on list: SmartList) -> Bool {
        guard !ids.isEmpty else { return false }
        if list == .logbook {
            model.complete(ids, undoManager: undoManager)
            return true
        }
        model.edit(ids, String(localized: "Move Todo"), undoManager) { t in
            switch list {
            case .today: t.start = PlanDate(.today()); t.someday = false
            case .someday: t.someday = true; t.start = nil
            case .inbox: t.project = nil; t.start = nil; t.someday = false
            case .anytime: t.someday = false
            case .upcoming, .logbook: break
            }
        }
        return true
    }

    // MARK: Notes and folders

    private var notesSection: some View {
        section("notes") {
            let stats = model.stats
            Button {
                model.openDailyNote(shell: shell)
            } label: {
                Label("Today’s Note", systemImage: "calendar.day.timeline.left")
            }
            #if os(macOS)
            .buttonStyle(.plain)
            #endif
            ListLink(selection: .allNotes) {
                Label("All Notes", systemImage: "note.text").badge(stats.notes)
            }
            .dropDestination(for: String.self) { items, _ in move(notes: DragPayload.noteIDs(items), to: nil) }
            FolderTree(parent: nil, folders: folders, collapsed: $collapsed) { folderRow($0, count: stats.perFolder[$0.recordID] ?? 0) }
            if stats.archived > 0 {
                ListLink(selection: .archive) {
                    Label("Archive", systemImage: "archivebox").badge(stats.archived)
                }
                .dropDestination(for: String.self) { items, _ in
                    let ids = DragPayload.noteIDs(items)
                    for id in ids { model.setArchived(id, true) }
                    return !ids.isEmpty
                }
            }
            ListLink(selection: .templates) {
                Label("Templates", systemImage: "doc.on.doc").badge(stats.templates)
            }
        } header: {
            HStack {
                Text("Notes")
                Spacer()
                Button("New Folder", systemImage: "folder.badge.plus") { newFolder(parent: nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
    }

    private func folderRow(_ folder: FolderItem, count: Int) -> some View {
        ListLink(selection: .folder(folder.recordID)) {
            Label(folder.name.isEmpty ? String(localized: "Untitled Folder") : folder.name, systemImage: "folder")
                .badge(count)
        }
        .dropDestination(for: String.self) { items, _ in move(notes: DragPayload.noteIDs(items), to: folder.recordID) }
        .contextMenu {
            Button("New Subfolder", systemImage: "folder.badge.plus") { newFolder(parent: folder.recordID) }
            Button("Rename…", systemImage: "pencil") {
                let id = folder.recordID
                prompts.name = NamePrompt(title: "Rename Folder", initial: folder.name) { name in
                    model.update(Folder.self, id: id) { $0.name = name }
                }
            }
            if folder.parentID != nil {
                Button("Move to Top Level", systemImage: "arrow.up.to.line") {
                    model.perform { try model.store.moveFolder(id: folder.recordID, toParent: nil) }
                }
            }
            Divider()
            Button("Delete Folder…", systemImage: "trash", role: .destructive) { confirmDelete(folder) }
        }
    }

    private func newFolder(parent: String?) {
        prompts.name = NamePrompt(title: parent == nil ? "New Folder" : "New Subfolder", confirm: "Create") { name in
            model.createFolder(named: name, parent: parent)
            if let parent { collapsed.remove(parent) }
        }
    }

    @discardableResult
    private func move(notes ids: [String], to folder: String?) -> Bool {
        guard !ids.isEmpty else { return false }
        // Moving a note into a folder also takes it out of the archive.
        for id in ids { model.update(Note.self, id: id) { $0.folder = folder; $0.archived = false } }
        return true
    }

    private func confirmDelete(_ folder: FolderItem) {
        let id = folder.recordID
        let count = (try? model.store.noteIDs(inFolderTree: id).count) ?? 0
        prompts.confirm = ConfirmPrompt(
            title: String(localized: "Delete “\(folder.name)”?"),
            message: count == 0
                ? String(localized: "The folder and its subfolders move to Recently Deleted.")
                : String(localized: "The folder, its subfolders and \(count) notes move to Recently Deleted. They are removed for good after 30 days.")
        ) {
            if case .folder(let selected) = shell.selection, (try? model.store.folderTree(id).contains(selected)) == true {
                shell.selection = .allNotes
            }
            model.perform { try model.store.trashFolder(id: id) }
        }
    }

    // MARK: Projects

    private struct Progress { var open = 0, done = 0 }

    /// Open and completed todos per project, counted in one pass.
    private var progress: [String: Progress] {
        var out: [String: Progress] = [:]
        for t in todos where t.parentID == nil {
            guard let p = t.projectID else { continue }
            if t.isOpen { out[p, default: Progress()].open += 1 } else { out[p, default: Progress()].done += 1 }
        }
        return out
    }

    private var projectsSection: some View {
        section("projects") {
            let progress = progress
            let live = Set(areas.map(\.recordID))
            // Projects without an area come first, also when their area was deleted.
            let grouped = Dictionary(grouping: projects.sortedByOrder()) { p in p.areaID.flatMap { live.contains($0) ? $0 : nil } }
            ForEach(grouped[nil] ?? []) { projectRow($0, progress[$0.recordID]) }
            ForEach(areas.sortedByOrder()) { area in
                let mine = grouped[area.recordID] ?? []
                if mine.isEmpty {
                    areaRow(area, open: 0)
                } else {
                    DisclosureGroup(isExpanded: Binding(
                        get: { !collapsed.contains(area.recordID) },
                        set: { if $0 { collapsed.remove(area.recordID) } else { collapsed.insert(area.recordID) } }
                    )) {
                        ForEach(mine) { projectRow($0, progress[$0.recordID]) }
                    } label: {
                        // The projects show their own counts while the area is open.
                        areaRow(area, open: collapsed.contains(area.recordID) ? mine.reduce(0) { $0 + (progress[$1.recordID]?.open ?? 0) } : 0)
                    }
                }
            }
        } header: {
            HStack {
                Text("Projects")
                Spacer()
                Menu {
                    Button("New Project…", systemImage: "folder") { prompts.newProject(model, shell) }
                    Button("New Area…", systemImage: "square.grid.2x2") { prompts.newArea(model) }
                } label: {
                    Image(systemName: "plus")
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel(Text("New project or area"))
                .help("New project or area")
            }
        }
    }

    private func areaRow(_ area: AreaItem, open: Int) -> some View {
        ListLink(selection: .area(area.recordID)) {
            Label(area.name.orUntitled(String(localized: "Untitled Area")), systemImage: "square.grid.2x2").badge(open)
        }
        .dropDestination(for: String.self) { items, _ in
            let ids = DragPayload.projectIDs(items)
            for id in ids { model.move(project: id, toArea: area.recordID) }
            return !ids.isEmpty
        }
        .contextMenu {
            Button("New Project…", systemImage: "folder.badge.plus") { prompts.newProject(model, shell, area: area.recordID) }
            Button("Rename…", systemImage: "pencil") {
                let id = area.recordID
                prompts.name = NamePrompt(title: "Rename Area", initial: area.name) { name in
                    model.update(Area.self, id: id) { $0.name = name }
                }
            }
            Divider()
            Button("Delete Area…", systemImage: "trash", role: .destructive) { prompts.deleteArea(area, model, shell) }
        }
    }

    private func projectRow(_ project: ProjectItem, _ progress: Progress?) -> some View {
        let open = progress?.open ?? 0, total = open + (progress?.done ?? 0)
        return ListLink(selection: .project(project.recordID)) {
            let isOverdue = project.isOverdue(today: .today())
            Label {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(project.displayTitle).lineLimit(2)
                    if isOverdue, let deadline = project.deadlineDate {
                        Image(systemName: "flag.fill")
                            .font(.caption2)
                            .modifier(ReadableOnSelection(style: .red))
                            .accessibilityLabel(Text("Overdue, was due \(deadline.displayText)"))
                    }
                }
            } icon: {
                ProgressRing(done: total - open, total: total)
            }
            .badge(open)
        }
        .help(help(for: project))
        #if os(macOS)
        // Drag onto an area to move it there.
        .itemProvider { NSItemProvider(object: DragPayload.project(project.recordID) as NSString) }
        #endif
        .dropDestination(for: String.self) { items, _ in
            let ids = DragPayload.todoIDs(items)
            model.edit(ids, String(localized: "Move to Project"), undoManager) { $0.project = project.recordID }
            return !ids.isEmpty
        }
        .contextMenu {
            Button("Rename…", systemImage: "pencil") {
                let id = project.recordID
                prompts.name = NamePrompt(title: "Rename Project", initial: project.title) { name in
                    model.update(Project.self, id: id) { $0.title = name }
                }
            }
            MoveToAreaMenu(project: project, areas: areas)
            Divider()
            CloseProjectItems(project: project)
            Button("Delete Project…", systemImage: "trash", role: .destructive) { prompts.deleteProject(project, model, shell) }
        }
    }

    /// The whole name, which the sidebar may cut off, and the deadline.
    private func help(for project: ProjectItem) -> String {
        guard let deadline = project.deadlineDate else { return project.displayTitle }
        let due = project.isOverdue(today: .today()) ? String(localized: "Was due \(deadline.displayText)") : String(localized: "Due \(deadline.displayText)")
        return project.displayTitle + "\n" + due
    }

    // MARK: Saved filters

    private var filtersSection: some View {
        section("filters") {
            let today = LocalDate.today()
            ForEach(filters.sortedByOrder()) { item in
                let saved = item.saved
                ListLink(selection: .filter(item.recordID)) {
                    Label(item.name.orUntitled(String(localized: "Untitled Filter")), systemImage: "line.3.horizontal.decrease.circle")
                        .badge(saved.apply(to: todos, projects: allProjects, today: today).count(where: \.isOpen))
                }
                .contextMenu {
                    Button("Edit Filter…", systemImage: "slider.horizontal.3") { prompts.editFilter(saved) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateFilter(saved) }
                    Divider()
                    Button("Delete Filter…", systemImage: "trash", role: .destructive) { prompts.deleteFilter(saved, model, shell) }
                }
            }
        } header: {
            HStack {
                Text("Filters")
                Spacer()
                Button("New Filter", systemImage: "plus") { prompts.newFilter(model) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
    }

    // MARK: Tags

    @ViewBuilder private var tagsSection: some View {
        // The most used first; the rest on request.
        let tags = model.stats.tags.sorted { ($0.notes + $0.todos, $1.name) > ($1.notes + $1.todos, $0.name) }
        if !tags.isEmpty {
            section("tags") {
                ForEach(showsAllTags ? tags : Array(tags.prefix(Self.usualTags))) { tag in
                    ListLink(selection: .tag(tag.name)) {
                        Label("#\(tag.name)", systemImage: "tag").badge(tag.notes + tag.todos)
                    }
                    .contextMenu {
                        Button("Rename…", systemImage: "pencil") {
                            prompts.name = NamePrompt(title: "Rename Tag", initial: tag.name) { name in
                                model.perform { try model.store.renameTag(tag.name, to: name) }
                                if shell.selection == .tag(tag.name) { shell.selection = .tag(name) }
                            }
                        }
                        Button("Delete Tag…", systemImage: "trash", role: .destructive) {
                            prompts.confirm = ConfirmPrompt(
                                title: String(localized: "Delete tag “\(tag.name)”?"),
                                message: String(localized: "The tag is removed from \(tag.notes + tag.todos) items. The notes and todos themselves stay.")
                            ) {
                                if shell.selection == .tag(tag.name) { shell.selection = .allNotes }
                                model.perform { try model.store.removeTag(tag.name) }
                            }
                        }
                    }
                }
                if tags.count > Self.usualTags {
                    Button(showsAllTags ? "Show Fewer Tags" : "Show \(tags.count - Self.usualTags) More Tags") {
                        withAnimation(.snappy(duration: 0.2)) { showsAllTags.toggle() }
                    }
                    .foregroundStyle(.secondary)
                    #if os(macOS)
                    .buttonStyle(.plain)
                    #endif
                }
            } header: {
                Text("Tags")
            }
        }
    }

    private static let usualTags = 10
}

/// Icons in the accent colour, which are white on the selected row, where the background has that colour.
struct SidebarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: { configuration.icon.modifier(ReadableOnSelection(style: .tint)) }
    }
}

/// Nested folders as disclosure groups (expanded unless collapsed by the user).
struct FolderTree<Row: View>: View {
    let parent: String?
    let folders: [FolderItem]
    @Binding var collapsed: Set<String>
    let row: (FolderItem) -> Row

    var body: some View {
        ForEach(folders.filter { $0.parentID == parent }.sortedByOrder()) { folder in
            if folders.contains(where: { $0.parentID == folder.recordID }) {
                DisclosureGroup(isExpanded: Binding(
                    get: { !collapsed.contains(folder.recordID) },
                    set: { if $0 { collapsed.remove(folder.recordID) } else { collapsed.insert(folder.recordID) } }
                )) {
                    FolderTree(parent: folder.recordID, folders: folders, collapsed: $collapsed, row: row)
                } label: {
                    row(folder)
                }
            } else {
                row(folder)
            }
        }
    }
}

/// A small circular progress indicator for projects.
struct ProgressRing: View {
    let done: Int
    let total: Int
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let fraction = total == 0 ? 0 : Double(done) / Double(total)
        let color = prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint)
        ZStack {
            Circle().stroke(color.opacity(0.6), lineWidth: 1.5)
            // A circle of diameter r stroked r wide fills a pie of radius r.
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, lineWidth: 5)
                .rotationEffect(.degrees(-90))
                .frame(width: 5, height: 5)
        }
        .frame(width: 14, height: 14)
        .accessibilityLabel(Text("\(done) of \(total) done"))
    }
}
