import NotebookCore
import NotebookData
import NotebookEditor
import SwiftData
import SwiftUI

/// A note: title field, metadata line and the rich text editor (Markdown on disk).
///
/// Title and body are saved after a short pause in typing; only the field you edited is
/// written, so a change to the same note's tags or folder from another device is kept.
struct NoteEditorView: View {
    let noteID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Query private var items: [NoteItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]
    @FocusState private var titleFocused: Bool
    @State private var editor = EditorController()
    @State private var showingTags = false
    @State private var showingHistory = false
    @State private var exporting: NoteExport.Format?
    /// Bumped after a restore: the title field and editor ignore stored text that matches their own
    /// recent saves, so they are rebuilt from the store instead.
    @State private var generation = 0

    init(noteID: String) {
        self.noteID = noteID
        _items = Query(filter: #Predicate<NoteItem> { $0.recordID == noteID })
    }

    var body: some View {
        Group {
            if let note = items.first, note.deletedAt == nil {
                editor(note)
            } else if items.first?.deletedAt != nil {
                ContentUnavailableView {
                    Label("In Recently Deleted", systemImage: "trash")
                } actions: {
                    Button("Restore") { model.perform { try model.store.restoreNote(id: noteID) } }
                }
            } else {
                ContentUnavailableView("Note not found", systemImage: "questionmark.folder")
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func editor(_ note: NoteItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DraftText(value: note.title, prompt: "Title", focus: $titleFocused) { new in
                model.update(Note.self, id: noteID) { $0.title = new }
            }
            .id(generation)
            .onSubmit { editor.focus() }
            .font(.title.bold())
            .textFieldStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 16)

            metadata(note)
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 4)

            ConflictBanner(path: RecordPath(.note, noteID)) { showingHistory = true }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            NotebookTextEditor(markdown: note.body, controller: editor) { new in
                model.update(Note.self, id: noteID) { $0.body = new }
            }
            .id(generation)
            .overlay(alignment: .topLeading) {
                if editor.isEmpty {
                    Text("Start writing…")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 20)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusedSceneValue(\.editor, editor)
        .toolbar {
            #if os(macOS)
            ToolbarItemGroup {
                FormatMenu(editor: editor)
                Button("Checklist", systemImage: "checklist") { editor.setBlock(.checklist(checked: false)) }
                    .help("Checklist (⇧⌘L)")
            }
            #endif
            ToolbarItemGroup {
                if !note.archived {
                    Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.fill" : "pin") {
                        model.update(Note.self, id: noteID) { $0.pinned.toggle() }
                    }
                }
                Button("Tags", systemImage: "tag") { showingTags = true }
                    .popover(isPresented: $showingTags) { tagsEditor(note) }
                Menu("More", systemImage: "ellipsis") {
                    MoveToFolderMenu(noteID: noteID, current: note.folderID)
                    Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") {
                        model.setArchived(noteID, !note.archived)
                    }
                    Button("Version History…", systemImage: "clock.arrow.circlepath") { showingHistory = true }
                    CopyLinkButton(item: .note(noteID))
                    Divider()
                    NoteExportMenu(noteID: noteID, title: note.title, editor: editor, exporting: $exporting)
                    Divider()
                    Button("Delete Note", systemImage: "trash", role: .destructive) {
                        model.perform { try model.store.trash(Note.self, id: noteID) }
                        #if os(macOS)
                        shell.detail = nil
                        #else
                        dismiss()
                        #endif
                    }
                }
            }
        }
        .sheet(isPresented: $showingHistory) {
            VersionHistoryView(path: RecordPath(.note, noteID)) { generation += 1 }
        }
        .noteExporter(noteID: noteID, title: note.title, editor: editor, format: $exporting, model: model)
        .onAppear {
            if note.title.isEmpty && note.body.isEmpty { titleFocused = true }
        }
    }

    private func metadata(_ note: NoteItem) -> some View {
        HStack(spacing: 12) {
            if note.archived {
                Label("Archived", systemImage: "archivebox")
            }
            if let folder = note.folderID.flatMap({ id in folders.first { $0.recordID == id } }) {
                Label(folder.name.orUntitled(String(localized: "Untitled Folder")), systemImage: "folder")
            }
            Text("Edited \(note.updated.formatted(.relative(presentation: .named)))")
            if !note.tags.isEmpty {
                Button(note.tags.map { "#\($0)" }.joined(separator: " ")) { showingTags = true }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func tagsEditor(_ note: NoteItem) -> some View {
        TagsEditorSheet(tags: note.tags) { new in
            model.update(Note.self, id: noteID) { $0.tags = new }
        }
    }
}

/// Tag editing in a popover (Mac) or sheet (iPhone).
struct TagsEditorSheet: View {
    let tags: [String]
    let onChange: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil }) private var notes: [NoteItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil }) private var todos: [TodoItem]

    var body: some View {
        NavigationStack {
            Form {
                TagsField(tags: tags, suggestions: TagUsage.from(notes: notes, todos: todos).map(\.name), onChange: onChange)
            }
            .formStyle(.grouped)
            .navigationTitle("Tags")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 320, minHeight: 200)
        .presentationDetents([.medium])
    }
}

/// Text styles and formatting, as a toolbar menu (Mac). The same commands are in the Format
/// menu with their keyboard shortcuts; on iPhone they are in the bar above the keyboard.
struct FormatMenu: View {
    let editor: EditorController

    var body: some View {
        Menu("Format", systemImage: "textformat") {
            Section {
                styleButton("Title", .heading(1))
                styleButton("Heading", .heading(2))
                styleButton("Subheading", .heading(3))
                styleButton("Body", .paragraph)
            }
            Section {
                styleButton("Bulleted List", .bullet)
                styleButton("Numbered List", .numbered)
                styleButton("Checklist", .checklist(checked: false))
                styleButton("Quote", .quote)
                styleButton("Code Block", .code(language: ""))
                Button("Divider") { editor.insertDivider() }
            }
            Section {
                markButton("Bold", .bold)
                markButton("Italic", .italic)
                markButton("Underline", .underline)
                markButton("Strikethrough", .strikethrough)
                markButton("Highlight", .highlight)
                markButton("Code", .code)
                Button("Link…") { editor.editLink() }
            }
        }
        .help("Format")
    }

    private func styleButton(_ title: LocalizedStringKey, _ kind: Block.Kind) -> some View {
        Toggle(title, isOn: Binding(get: { editor.isActive(kind) }, set: { _ in editor.setBlock(kind) }))
    }

    private func markButton(_ title: LocalizedStringKey, _ mark: InlineMarks) -> some View {
        Toggle(title, isOn: Binding(get: { editor.marks.contains(mark) }, set: { _ in editor.toggle(mark) }))
    }
}
