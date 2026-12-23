import NotebookCore
import NotebookData
import NotebookEditor
import QuickLook
import SwiftData
import SwiftUI

/// Deleted notes, todos, projects, areas, filters, board sections and folders, with Restore and Delete Now for one
/// or several of them. Files are removed for good after 30 days, or right away when you delete them here.
///
/// A click (Mac) shows an item in the detail column, a tap on a note or todo (iPhone) pushes it. Several are chosen
/// with ⌘- or ⇧-click and ⌘A, or after Select on the iPhone.
struct TrashContent: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt != nil }, sort: \NoteItem.deletedAt, order: .reverse) private var notes: [NoteItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt != nil }, sort: \TodoItem.deletedAt, order: .reverse) private var todos: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt != nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt != nil }) private var folders: [FolderItem]
    @Query(filter: #Predicate<AreaItem> { $0.deletedAt != nil }) private var areas: [AreaItem]
    @Query(filter: #Predicate<FilterItem> { $0.deletedAt != nil }) private var filters: [FilterItem]
    @Query(filter: #Predicate<BoardSectionItem> { $0.deletedAt != nil }) private var sections: [BoardSectionItem]
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif

    var body: some View {
        let groups = groups
        let paths = groups.flatMap { $0.rows.map(\.path) }
        list(groups)
            .overlay {
                if paths.isEmpty {
                    ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("Deleted items stay here for 30 days, so you can restore them."))
                }
            }
            .navigationTitle("Recently Deleted")
            .toolbar { toolbar(paths) }
            // Restored or removed, here or on another device.
            .onChange(of: paths) {
                let left = shell.deletedSelection.intersection(paths)
                if left != shell.deletedSelection { shell.deletedSelection = left }
                #if os(iOS)
                if paths.isEmpty { editMode = .inactive }
                #endif
            }
    }

    // MARK: Rows

    private struct Row: Identifiable {
        let path: RecordPath
        let title: String
        let symbol: String
        let deleted: Date?
        var id: RecordPath { path }
    }

    private struct RowGroup: Identifiable {
        let id: RecordKind
        let title: LocalizedStringKey
        let rows: [Row]
    }

    private var groups: [RowGroup] {
        // Items being removed for good disappear at once, before the sync pass finishes.
        let gone = model.pendingPurge
        func group<Item>(_ kind: RecordKind, _ title: LocalizedStringKey, _ symbol: String, _ items: [Item],
                         _ row: (Item) -> (id: String, title: String, deleted: Date?)) -> RowGroup {
            RowGroup(id: kind, title: title, rows: items.compactMap {
                let r = row($0), path = RecordPath(kind, r.id)
                return gone.contains(path) ? nil : Row(path: path, title: r.title, symbol: symbol, deleted: r.deleted)
            })
        }
        return [
            group(.folder, "Folders", "folder", folders) { ($0.recordID, $0.name.orUntitled(String(localized: "Untitled Folder")), $0.deletedAt) },
            group(.project, "Projects", "folder.badge.gearshape", projects) { ($0.recordID, $0.title.orUntitled(String(localized: "Untitled Project")), $0.deletedAt) },
            group(.area, "Areas", "square.grid.2x2", areas) { ($0.recordID, $0.name.orUntitled(String(localized: "Untitled Area")), $0.deletedAt) },
            group(.filter, "Filters", "line.3.horizontal.decrease.circle", filters) { ($0.recordID, $0.name.orUntitled(String(localized: "Untitled Filter")), $0.deletedAt) },
            group(.section, "Board Sections", "rectangle.split.1x2", sections) { ($0.recordID, $0.name.orUntitled(String(localized: "Untitled Section")), $0.deletedAt) },
            group(.note, "Notes", "note.text", notes) { ($0.recordID, $0.title.orUntitled(), $0.deletedAt) },
            group(.todo, "Todos", "checklist", todos) { ($0.recordID, $0.title.orUntitled(), $0.deletedAt) },
        ].filter { !$0.rows.isEmpty }
    }

    private func list(_ groups: [RowGroup]) -> some View {
        @Bindable var shell = shell
        #if os(macOS)
        return List(selection: $shell.deletedSelection) { rows(groups) }
            .modifier(OnCanvas())
            .onKeyPress(.escape) {
                guard shell.deletedSelection.count > 1 else { return .ignored }
                shell.deletedSelection = []
                return .handled
            }
            .onDeleteCommand(perform: shell.deletedSelection.isEmpty ? nil : { deleteNow(Array(shell.deletedSelection)) })
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if shell.deletedSelection.count > 1 { selectionBar }
            }
            .animation(.snappy(duration: 0.2), value: shell.deletedSelection.count > 1)
        #else
        // Outside of selecting, a tap opens a row and must not leave it chosen.
        return List(selection: isSelecting ? $shell.deletedSelection : nil) { rows(groups) }
            .modifier(OnCanvas())
            .environment(\.editMode, $editMode)
            .navigationBarBackButtonHidden(isSelecting)
            // The bar with Restore and Delete takes the place of the tabs.
            .toolbarVisibility(isSelecting ? .hidden : .automatic, for: .tabBar)
            .onDisappear { shell.deletedSelection = [] }
        #endif
    }

    private func rows(_ groups: [RowGroup]) -> some View {
        ForEach(groups) { group in
            Section(group.title) {
                ForEach(group.rows) { row($0) }
            }
        }
    }

    @ViewBuilder private func row(_ row: Row) -> some View {
        Group {
            #if os(macOS)
            label(row)
            #else
            // The others have nothing more to show.
            if row.path.kind == .note || row.path.kind == .todo {
                NavigationLink(value: Route.deleted(row.path)) { label(row) }
            } else {
                label(row)
            }
            #endif
        }
        .tag(row.path)
        .swipeActions(edge: .leading) {
            Button("Restore", systemImage: "arrow.uturn.backward") { restore([row.path]) }.tint(model.appearance.accentColor)
        }
        .swipeActions(edge: .trailing) {
            // Not `role: .destructive`: that hides the row at once, before the confirmation is answered.
            Button("Delete Now", systemImage: "trash") { deleteNow([row.path]) }
                .tint(.red)
        }
        .contextMenu {
            // Everything chosen, if the row is part of that.
            let targets = shell.deletedSelection.contains(row.path) ? Array(shell.deletedSelection) : [row.path]
            Button("Restore", systemImage: "arrow.uturn.backward") { restore(targets) }
            Divider()
            Button("Delete Now…", systemImage: "trash", role: .destructive) { deleteNow(targets) }
        }
    }

    private func label(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(row.title, systemImage: row.symbol)
                Spacer()
                if !isSelecting {
                    Button("Restore") { restore([row.path]) }.buttonStyle(.borderless)
                }
            }
            if let deleted = row.deleted {
                DeletedDateText(date: deleted)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Several at once

    #if os(macOS)
    private var isSelecting: Bool { shell.deletedSelection.count > 1 }

    private var selectionBar: some View {
        let chosen = Array(shell.deletedSelection)
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Text("\(chosen.count) selected").monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button("Restore") { restore(chosen) }
                Button("Delete Now…", role: .destructive) { deleteNow(chosen) }
                    .foregroundStyle(.red)
                    .help("Remove these items for good (⌫)")
                Button("Clear Selection", systemImage: "xmark") { shell.deletedSelection = [] }
                    .labelStyle(.iconOnly)
                    .help("Clear the selection (Esc)")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(.bar)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
    #else
    private var isSelecting: Bool { editMode.isEditing }

    private func endSelecting() {
        withAnimation { editMode = .inactive }
        shell.deletedSelection = []
    }
    #endif

    @ToolbarContentBuilder private func toolbar(_ paths: [RecordPath]) -> some ToolbarContent {
        #if os(iOS)
        if isSelecting {
            let chosen = Array(shell.deletedSelection)
            ToolbarItem(placement: .topBarLeading) {
                let all = chosen.count == paths.count
                Button(all ? "Deselect All" : "Select All") { shell.deletedSelection = all ? [] : Set(paths) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { endSelecting() }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Restore") { restore(chosen) }.disabled(chosen.isEmpty)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Text(chosen.isEmpty ? "Select Items" : "\(chosen.count) selected")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Delete", role: .destructive) { deleteNow(chosen) }.tint(.red).disabled(chosen.isEmpty)
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button("Select") { withAnimation { editMode = .active } }.disabled(paths.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) { emptyButton(paths) }
        }
        #else
        ToolbarItem(placement: .primaryAction) { emptyButton(paths) }
        #endif
    }

    private func emptyButton(_ paths: [RecordPath]) -> some View {
        Button("Empty", systemImage: "trash.slash", role: .destructive) {
            prompts.confirm = ConfirmPrompt(
                title: String(localized: "Delete \(paths.count) items now?"),
                message: String(localized: "They are removed from the folder and from all your devices. This can’t be undone."),
                confirm: "Delete Now"
            ) {
                model.emptyTrash()
            }
        }
        .disabled(paths.isEmpty)
        .help("Remove everything in Recently Deleted for good")
    }

    private func restore(_ paths: [RecordPath]) {
        model.restoreDeleted(paths, undoManager: undoManager)
        #if os(iOS)
        if isSelecting { endSelecting() }
        #endif
    }

    private func deleteNow(_ paths: [RecordPath]) {
        prompts.deleteNow(paths, model) {
            #if os(iOS)
            if isSelecting { endSelecting() }
            #endif
        }
    }
}

extension PromptState {
    /// Asks, then removes items in Recently Deleted for good.
    func deleteNow(_ paths: [RecordPath], _ model: AppModel, then done: @escaping () -> Void = {}) {
        guard !paths.isEmpty else { return }
        confirm = ConfirmPrompt(
            title: paths.count == 1 ? String(localized: "Delete it now?") : String(localized: "Delete \(paths.count) items now?"),
            message: paths.count == 1 ? String(localized: "It is removed from the folder and from all your devices. This can’t be undone.")
                : String(localized: "They are removed from the folder and from all your devices. This can’t be undone."),
            confirm: "Delete Now"
        ) {
            model.deleteForever(paths)
            done()
        }
    }
}

/// "Deleted 2 hours ago · removed in 30 days"
private struct DeletedDateText: View {
    let date: Date

    var body: some View {
        let days = max(0, 30 - (Calendar.current.dateComponents([.day], from: date, to: .now).day ?? 0))
        Text("Deleted \(date.formatted(.relative(presentation: .named))) · removed in \(days) days")
    }
}

// MARK: - One item

/// Something in Recently Deleted, to read before you decide: nothing in it can be changed until it is restored.
struct DeletedItemView: View {
    let path: RecordPath
    @Environment(AppModel.self) private var model
    @Environment(PromptState.self) private var prompts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            switch path.kind {
            case .note: DeletedNote(noteID: path.id)
            case .todo: DeletedTodo(todoID: path.id)
            default: other
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { model.appearance.surfaces.page.ignoresSafeArea() }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Restore", systemImage: "arrow.uturn.backward") {
                    model.restoreDeleted([path], undoManager: undoManager)
                    leave()
                }
                .help("Restore this item")
                Button("Delete Now…", systemImage: "trash", role: .destructive) { prompts.deleteNow([path], model, then: leave) }
                    .help("Remove this item for good")
            }
        }
    }

    /// On the Mac the list lets go of the row by itself.
    private func leave() {
        #if os(iOS)
        dismiss()
        #endif
    }

    /// A folder, project and so on (Mac): what was in it is listed by itself.
    @ViewBuilder private var other: some View {
        if let entry = try? model.store.record(path), let deleted = entry.content.deleted {
            let title = (entry.content["title"] ?? entry.content["name"])?.scalarText ?? ""
            ContentUnavailableView {
                Label(title.orUntitled(), systemImage: "trash")
            } description: {
                DeletedDateText(date: deleted)
            }
        }
    }
}

/// Shown for a moment, or where another device restored or removed the item.
private struct NotDeletedAnymore: View {
    var body: some View {
        ContentUnavailableView("No longer in Recently Deleted", systemImage: "trash.slash")
    }
}

private struct DeletedNote: View {
    let noteID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var items: [NoteItem]
    /// Image or file being previewed (Quick Look).
    @State private var previewURL: URL?
    @State private var editor = {
        let editor = EditorController()
        editor.isEditable = false
        return editor
    }()

    init(noteID: String) {
        self.noteID = noteID
        _items = Query(filter: #Predicate<NoteItem> { $0.recordID == noteID })
    }

    var body: some View {
        Group {
            if let note = items.first, let deleted = note.deletedAt {
                if let text = model.store.readableText(of: note) {
                    page(note, text: text, deleted: deleted)
                } else {
                    LockedNoteView(noteID: noteID, title: note.title)
                }
            } else {
                NotDeletedAnymore()
            }
        }
        .onChange(of: model.store.vault.isOpen) { _, isOpen in
            if !isOpen, items.first?.isLocked == true { previewURL = nil }
        }
    }

    private func page(_ note: NoteItem, text: String, deleted: Date) -> some View {
        // As in `NoteEditorView`: a change of Dynamic Type lays the note out again.
        let _ = typeSize
        let style = model.appearance.editorStyle
        return VStack(alignment: .leading, spacing: 0) {
            Text(note.title.orUntitled())
                .font(.system(.title, design: style.design.fontDesign, weight: .bold))
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, EditorStyle.margin)
                .editorColumn(style)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 4) {
                DeletedDateText(date: deleted)
                HStack(spacing: 12) {
                    if let folder { Label(folder, systemImage: "folder") }
                    if !note.tagNames.isEmpty { Text(note.tagNames.map { "#\($0)" }.joined(separator: " ")) }
                }
                .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, EditorStyle.margin)
            .editorColumn(style)
            .padding(.top, 6)
            .padding(.bottom, 4)

            // Never editable, so there is nothing to save.
            NotebookTextEditor(markdown: text, style: style, controller: editor) { _ in }
                .overlay(alignment: .topLeading) {
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("No text")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, EditorStyle.margin)
                            .editorColumn(style)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(CoversWhenLeaving(isOn: note.isLocked))
        .quickLookPreview($previewURL)
        .onAppear(perform: connectEditor)
    }

    /// The name of its folder, also if that was deleted too.
    private var folder: String? {
        guard let id = items.first?.folderID, let folder = try? model.store.record(Folder.self, id: id) else { return nil }
        return folder.name.orUntitled(String(localized: "Untitled Folder"))
    }

    /// Images show, and links and files open.
    private func connectEditor() {
        let model = model, shell = shell, noteID = noteID, openURL = openURL
        editor.resolveAttachment = model.attachmentResolver
        editor.openAttachmentData = model.attachmentOpener
        editor.openLink = { link in
            guard let url = model.open(link, from: noteID, shell: shell, openURL: { openURL($0) }) else { return }
            Task { previewURL = await model.readableAttachment(url) }
        }
    }
}

private struct DeletedTodo: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [TodoItem]
    @Query private var subtasks: [TodoItem]

    init(todoID: String) {
        self.todoID = todoID
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
        _subtasks = Query(filter: #Predicate<TodoItem> { $0.parentID == todoID && $0.deletedAt != nil })
    }

    var body: some View {
        // Comments and reminders are not in the query projection; read the record (it changes with the item).
        if let deleted = items.first?.deletedAt, let todo = try? model.store.record(Todo.self, id: todoID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        DeletedDateText(date: deleted)
                        if let parent = todo.parent, let title = (try? model.store.record(Todo.self, id: parent))?.title {
                            Text("Subtask of “\(title.orUntitled())”")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    TodoReadout(todo: todo, subtasks: deletedAlong(at: deleted))
                }
                .padding(20)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            NotDeletedAnymore()
        }
    }

    /// Those that come back with it (see `IndexStore.restoreTodo`), and not those deleted one by one before.
    private func deletedAlong(at date: Date) -> [TodoItem] {
        subtasks.filter { sub in
            guard let deleted = sub.deletedAt, !model.pendingPurge.contains(RecordPath(.todo, sub.recordID)) else { return false }
            return abs(deleted.timeIntervalSince(date)) < 2
        }.sortedByOrder()
    }
}
