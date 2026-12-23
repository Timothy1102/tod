import NotebookCore
import NotebookData
import NotebookEditor
import QuickLook
import SwiftData
import SwiftUI

/// A note: title field, metadata line and the rich text editor (Markdown on disk).
///
/// Title and body are saved after a short pause in typing; only the field you edited is
/// written, so a change to the same note's tags or folder from another device is kept.
struct NoteEditorView: View {
    let noteID: String
    /// The menu bar popup has no toolbar: the note's actions are in a bar above the title instead.
    let showsActionBar: Bool
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.undoManager) private var undoManager
    @Query private var items: [NoteItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]
    /// Todos made from lines of this note (their lines show a badge).
    @Query private var lineTodos: [TodoItem]
    /// Image or file being previewed (Quick Look).
    @State private var previewURL: URL?
    @FocusState private var titleFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor = EditorController()
    @State private var showingTags = false
    @State private var showingHistory = false
    @State private var exporting: NoteExport.Format?
    /// Bumped after a restore: the title field and editor ignore stored text that matches their own
    /// recent saves, so they are rebuilt from the store instead.
    @State private var generation = 0

    init(noteID: String, showsActionBar: Bool = false) {
        self.noteID = noteID
        self.showsActionBar = showsActionBar
        _items = Query(filter: #Predicate<NoteItem> { $0.recordID == noteID })
        _lineTodos = Query(filter: #Predicate<TodoItem> { $0.sourceNoteID == noteID && $0.deletedAt == nil })
    }

    var body: some View {
        Group {
            if let note = items.first, note.deletedAt == nil {
                if let text = model.store.readableText(of: note) {
                    editor(note, text: text)
                } else {
                    locked(note)
                }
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
        .onAppear {
            // Discarded while the other tab of the menu bar popup was in front.
            if model.discardedNotes.contains(noteID), shell.detail == .note(noteID) { shell.detail = nil }
        }
        .onDisappear { model.discardIfEmpty(noteID, unlessOpenIn: shell) }
        .onChange(of: model.store.vault.isOpen) { _, isOpen in
            // Nothing that shows the text of a locked note stays, or comes back with the next unlocking.
            guard !isOpen, items.first?.isLocked == true else { return }
            showingHistory = false
            previewURL = nil
            exporting = nil
        }
    }

    /// A locked note before the password was entered: what lists show can still be changed, its text can't be seen.
    private func locked(_ note: NoteItem) -> some View {
        VStack(spacing: 0) {
            #if os(macOS)
            if showsActionBar {
                DetailActionBar {
                    RelativeDateText(date: note.updated) { String(localized: "Edited \($0)") }
                } actions: {
                    noteControls(note, isReadable: false)
                    Button("Delete Note", systemImage: "trash") { delete() }
                        .help("Delete this note")
                }
            }
            #endif
            LockedNoteView(noteID: noteID, title: note.title)
        }
        .background { model.appearance.surfaces.page.ignoresSafeArea() }
        .toolbar {
            if !showsActionBar {
                ToolbarItemGroup { noteControls(note, isReadable: false) }
            }
        }
        // Opened again, it is ready to edit like any other note.
        .onAppear { editor.isEditable = true }
    }

    /// - Parameter text: the note's Markdown, decrypted if it is locked.
    private func editor(_ note: NoteItem, text: String) -> some View {
        // Reading the text size here makes a change of Dynamic Type lay the note out again.
        let _ = typeSize
        let style = model.appearance.editorStyle
        return VStack(alignment: .leading, spacing: 0) {
            #if os(macOS)
            if showsActionBar { actionBar(note) }
            #endif
            Group {
                if editor.isEditable {
                    DraftText(value: note.title, prompt: "Title", focus: $titleFocused) { new in
                        model.update(Note.self, id: noteID) { $0.title = new }
                    }
                    .id(generation)
                    .onSubmit { editor.focus() }
                } else {
                    Text(note.title.orUntitled())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(showsActionBar ? .title2 : .title, design: style.design.fontDesign, weight: .bold))
            .textFieldStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, EditorStyle.margin)
            .editorColumn(style)
            .padding(.top, showsActionBar ? 10 : 16)
            .padding(.bottom, showsActionBar ? 2 : 0)

            if !showsActionBar {
                metadata(note)
                    .padding(.horizontal, EditorStyle.margin)
                    .editorColumn(style)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
            }

            ConflictBanner(path: RecordPath(.note, noteID)) { showingHistory = true }
                .padding(.horizontal, 16)
                .editorColumn(style)
                .padding(.bottom, 6)

            if let day = note.dailyDate {
                DailyNoteHeader(day: day)
                    .padding(.horizontal, 16)
                    .editorColumn(style)
                    .padding(.bottom, 6)
            }
            if note.isTemplate {
                TemplateBanner(noteID: noteID, kind: note.template ?? .note)
                    .padding(.horizontal, 16)
                    .editorColumn(style)
                    .padding(.bottom, 6)
            }

            NotebookTextEditor(markdown: text, style: style, controller: editor) { new in
                model.perform { try model.store.setText(new, ofNote: noteID) }
                model.notesInUse()
            }
            .id(generation)
            .overlay(alignment: .topLeading) {
                if editor.isEmpty && editor.isEditable {
                    Text(note.isTemplate ? "Write the template. {{date}}, {{time}} and {{weekday}} are filled in for each new note." : "Start writing…")
                        .font(.system(size: style.size, design: style.design.fontDesign))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, EditorStyle.margin)
                        .editorColumn(style)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .overlay { LinkSuggestionsOverlay(editor: editor) { model.pick($0, in: noteID, editor: editor) } }

            BacklinksBar(noteID: noteID, title: note.title)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // `ignoresSafeArea`, so it also goes on behind the keyboard and the bar over it.
        .background { model.appearance.surfaces.page.ignoresSafeArea() }
        .modifier(CoversWhenLeaving(isOn: note.isLocked))
        .focusedSceneValue(\.editor, editor)
        .onAppear(perform: connectEditor)
        .onChange(of: Set(lineTodos.compactMap(\.sourceAnchor)), initial: true) { _, anchors in editor.linkedAnchors = anchors }
        .onChange(of: editor.linkQuery) { _, query in
            editor.linkSuggestions = query.map { model.linkSuggestions(for: $0, excluding: noteID) } ?? []
        }
        #if os(iOS)
        // The bar above the keyboard, or at the bottom with a hardware keyboard, would lie on top of the tabs.
        .toolbarVisibility(editor.isFocused && editor.isEditable ? .hidden : .automatic, for: .tabBar)
        #endif
        .quickLookPreview($previewURL)
        .toolbar {
            if !showsActionBar {
                #if os(macOS)
                ToolbarItemGroup { writingControls.disabled(!editor.isEditable) }
                #endif
                ToolbarItemGroup { noteControls(note) }
            }
        }
        .sheet(isPresented: $showingHistory) {
            VersionHistoryView(path: RecordPath(.note, noteID)) { generation += 1 }
        }
        .noteExporter(noteID: noteID, title: note.title, editor: editor, format: $exporting, model: model)
        .onAppear {
            if note.title.isEmpty && text.isEmpty { titleFocused = true }
        }
    }

    #if os(macOS)
    @ViewBuilder private var writingControls: some View {
        FormatMenu(editor: editor)
        Button("Checklist", systemImage: "checklist") { editor.setBlock(.checklist(checked: false)) }
            .help("Checklist (⇧⌘L)")
        Menu("Insert", systemImage: "paperclip") {
            Button("Image or File…", systemImage: "photo.on.rectangle") { editor.chooseFiles() }
            Button("Link to Note", systemImage: "link.badge.plus") { editor.startNoteLink() }
            Divider()
            Button("Make Todo from Line", systemImage: "checklist") { editor.makeTodoFromLine() }
        }
        .help("Insert an image, a file or a link to a note")
    }

    private func actionBar(_ note: NoteItem) -> some View {
        DetailActionBar {
            // As much as there is room for.
            ViewThatFits(in: .horizontal) {
                metadata(note)
                RelativeDateText(date: note.updated) { String(localized: "Edited \($0)") }
                Color.clear.frame(width: 0, height: 0)
            }
        } actions: {
            writingControls.disabled(!editor.isEditable)
            Divider().frame(height: 14)
            noteControls(note)
            Button("Delete Note", systemImage: "trash") { delete() }
                .help("Delete this note")
        }
    }
    #endif

    /// - Parameter isReadable: false for a locked note, until the password was entered.
    @ViewBuilder private func noteControls(_ note: NoteItem, isReadable: Bool = true) -> some View {
        if isReadable {
            Button(editor.isEditable ? "View Only" : "Edit", systemImage: editor.isEditable ? "eye" : "pencil") { editor.isEditable.toggle() }
                .help(editor.isEditable ? "View only, so nothing is changed by accident (⇧⌘E)" : "Edit this note (⇧⌘E)")
            if note.isLocked {
                Button("Lock Now", systemImage: "lock.open") { model.closeLockedNotes() }
                    .help("Lock this note again")
            }
        }
        if !note.archived && !note.isTemplate {
            Button(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.fill" : "pin") {
                model.update(Note.self, id: noteID) { $0.pinned.toggle() }
            }
            .help(note.pinned ? "Unpin" : "Pin")
        }
        Button("Tags", systemImage: "tag") { showingTags = true }
            .help("Tags")
            .popover(isPresented: $showingTags) { tagsEditor(note) }
        Menu("More", systemImage: "ellipsis") {
            MoveToFolderMenu(noteID: noteID, current: note.folderID)
            if !note.isTemplate {
                Button(note.archived ? "Unarchive" : "Archive", systemImage: note.archived ? "tray.and.arrow.up" : "archivebox") {
                    model.setArchived(noteID, !note.archived)
                }
            }
            if note.isTemplate {
                Button("Stop Using as Template", systemImage: "doc.on.doc") {
                    model.perform { try model.store.setTemplate(noteID, nil) }
                }
            } else if note.dailyDate == nil && !note.isLocked {
                Button("Use as Template", systemImage: "doc.on.doc") {
                    model.perform { try model.store.setTemplate(noteID, .note) }
                }
            }
            if !note.isTemplate { LockMenuItems(noteIDs: [noteID], isLocked: note.isLocked) }
            if isReadable { Button("Version History…", systemImage: "clock.arrow.circlepath") { showingHistory = true } }
            CopyLinkButton(item: .note(noteID))
            Divider()
            if isReadable {
                NoteExportMenu(noteID: noteID, title: note.title, editor: editor, exporting: $exporting)
                Divider()
            }
            Button("Delete Note", systemImage: "trash", role: .destructive, action: delete)
        }
    }

    private func delete() {
        model.trashNote(noteID, undoManager: undoManager)
        #if os(macOS)
        shell.detail = nil
        #else
        dismiss()
        #endif
    }

    /// Gives the editor what it needs from the app: the sync folder for attachments, and what links,
    /// "Make Todo" and picked suggestions do.
    private func connectEditor() {
        let model = model, shell = shell, noteID = noteID, editor = editor, openURL = openURL
        editor.resolveAttachment = model.attachmentResolver
        editor.openAttachmentData = model.attachmentOpener
        editor.storeAttachment = { await model.storeAttachment($0, inNote: noteID) }
        editor.openLink = { link in
            guard let url = model.open(link, from: noteID, shell: shell, openURL: { openURL($0) }) else { return }
            Task { previewURL = await model.readableAttachment(url) }
        }
        editor.makeTodo = { anchor, title, checked in
            model.makeTodo(fromLine: anchor, title: title, checked: checked, inNote: noteID, shell: shell)
        }
        editor.pickSuggestion = { model.pick($0, in: noteID, editor: editor) }
        model.openEditors.add(editor)
    }

    private func metadata(_ note: NoteItem) -> some View {
        HStack(spacing: 12) {
            if !editor.isEditable {
                Label("View Only", systemImage: "eye")
            }
            if note.isTemplate {
                Label(note.template == .daily ? "Daily Note Template" : "Template", systemImage: "doc.on.doc")
            }
            if note.archived {
                Label("Archived", systemImage: "archivebox")
            }
            if let folder = note.folderID.flatMap({ id in folders.first { $0.recordID == id } }) {
                Label(folder.name.orUntitled(String(localized: "Untitled Folder")), systemImage: "folder")
            }
            RelativeDateText(date: note.updated) { String(localized: "Edited \($0)") }
            if !note.tagNames.isEmpty {
                Button(note.tagNames.map { "#\($0)" }.joined(separator: " ")) { showingTags = true }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func tagsEditor(_ note: NoteItem) -> some View {
        TagsEditorSheet(tags: note.tagNames) { new in
            model.update(Note.self, id: noteID) { $0.tags = new }
        }
    }
}

/// Tag editing in a popover (Mac) or sheet (iPhone).
struct TagsEditorSheet: View {
    let tags: [String]
    let onChange: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        #if os(macOS)
        TagsField(tags: tags, suggestions: model.stats.tags.map(\.name), onChange: onChange)
            .textFieldStyle(.roundedBorder)
            .padding(14)
            .frame(width: 280)
        #else
        NavigationStack {
            CardForm {
                TagsField(tags: tags, suggestions: model.stats.tags.map(\.name), onChange: onChange)
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        #endif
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
