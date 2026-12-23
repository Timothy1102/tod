import NotebookCore
import NotebookData
import NotebookEditor
import SwiftData
import SwiftUI

/// The todo's comments, oldest first, and a field to add one.
struct CommentsSection: View {
    let todoID: String
    /// Scrolls the field being written in back into view: it grows, and would slide under the keyboard.
    let reveal: (CommentField) -> Void
    @Environment(AppModel.self) private var model
    @Query private var items: [TodoItem]
    @State private var draft = PicturedText()
    /// The comment being changed, and what it says by now.
    @State private var editing: String?
    @State private var edited = PicturedText()
    @State private var deleting: String?
    @FocusState private var writing: Bool
    @FocusState private var editFocused: Bool

    init(todoID: String, reveal: @escaping (CommentField) -> Void) {
        self.todoID = todoID
        self.reveal = reveal
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        // The query projection only has the text, for search, and the pictures. Reading them here makes the view follow them.
        let count = items.first?.commentCount ?? 0
        let _ = (items.first?.commentText, items.first?.commentPictureSources)
        let comments = count > 0 ? (try? model.store.record(Todo.self, id: todoID))?.comments ?? [] : []
        Section {
            ForEach(comments) { comment in
                if editing == comment.id {
                    editor
                } else {
                    row(comment)
                }
            }
            composer
        } header: {
            if count == 0 { Text("Comments") } else { Text("Comments \(count)") }
        }
    }

    private func row(_ comment: TodoComment) -> some View {
        let content = comment.content
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    if !content.text.isEmpty {
                        Text(content.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Group {
                        let date = comment.created.formatted(date: .abbreviated, time: .shortened)
                        if comment.edited == nil { Text(date) } else { Text("\(date) · Edited") }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                PictureThumbnails(sources: content.sources)
            }
            Spacer(minLength: 8)
            Menu {
                actions(comment)
            } label: {
                Image(systemName: "ellipsis").frame(minWidth: 28, minHeight: 28).contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Comment options"))
        }
        .swipeActions {
            // Not the destructive role: the row would leave before the question is answered.
            Button("Delete", systemImage: "trash") { deleting = comment.id }.tint(.red)
        }
        .confirmationDialog("Delete this comment?", isPresented: Binding(get: { deleting == comment.id }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Comment", role: .destructive) {
                model.removeComment(comment, ofTodo: todoID)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can’t be undone.")
        }
    }

    @ViewBuilder
    private func actions(_ comment: TodoComment) -> some View {
        Button("Edit", systemImage: "pencil") {
            edited = comment.content
            editing = comment.id
            editFocused = true
        }
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = comment.id }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Comment", text: $edited.text, axis: .vertical)
                .labelsHidden()
                .focused($editFocused)
                #if os(macOS)
                .onSubmit(saveEdit)
                #endif
            // The files stay until the change is saved, in case it is cancelled.
            PictureThumbnails(sources: edited.sources) { source in edited.pictures.removeAll { $0.source == source } }
            HStack {
                AddPictureButton(add: addToEdit)
                Spacer()
                Button("Cancel") { editing = nil }
                Button("Save", action: saveEdit)
                    .fontWeight(.semibold)
                    .disabled(edited.isBlank)
            }
            .buttonStyle(.borderless)
        }
        .takesPictures(isWriting: editFocused, add: addToEdit)
        .onAppear { editFocused = true }
        .modifier(KeepsInView(isActive: editFocused) { reveal(.editor) })
        .id(CommentField.editor)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom) {
                // Return starts a new line on iPhone; on the Mac it adds the comment (Option-Return: new line).
                TextField("Add comment", text: $draft.text, prompt: Text("Add comment"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(1...8)
                    .focused($writing)
                    #if os(macOS)
                    .onSubmit(add)
                    #endif
                AddPictureButton(add: addToDraft)
                if !draft.isBlank {
                    Button(action: add) {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Add comment"))
                }
            }
            PictureThumbnails(sources: draft.sources) { source in draft.pictures.removeAll { $0.source == source } }
        }
        .takesPictures(isWriting: writing, add: addToDraft)
        .modifier(KeepsInView(isActive: writing) { reveal(.composer) })
        // An unfinished comment is still there after closing and reopening the todo.
        .onAppear { if draft == PicturedText() { draft = model.commentDrafts[todoID] ?? PicturedText() } }
        .onChange(of: draft) { _, new in model.commentDrafts[todoID] = new == PicturedText() ? nil : new }
        .id(CommentField.composer)
    }

    private func addToDraft(_ inputs: [AttachmentInput]) {
        Task {
            draft.pictures += await model.storePictures(inputs, forTodo: todoID)
            // The todo may have been closed by now.
            model.commentDrafts[todoID] = draft == PicturedText() ? nil : draft
        }
    }

    private func addToEdit(_ inputs: [AttachmentInput]) {
        Task {
            let id = editing
            let pictures = await model.storePictures(inputs, forTodo: todoID)
            if editing == id { edited.pictures += pictures }
        }
    }

    private func add() {
        guard !draft.isBlank else { return }
        model.update(Todo.self, id: todoID) { $0.addComment(draft.markdown) }
        draft = PicturedText()
        #if os(iOS)
        writing = false
        #endif
    }

    private func saveEdit() {
        guard let id = editing, !edited.isBlank else { return }
        let before = (try? model.store.record(Todo.self, id: todoID))?.comments.first { $0.id == id }?.content.sources ?? []
        model.update(Todo.self, id: todoID) { $0.editComment(id, text: edited.markdown) }
        model.checkLater(before.filter { !edited.sources.contains($0) })
        editing = nil
    }
}

/// The rows a comment is written in, as scroll targets.
enum CommentField: Hashable { case composer, editor }

/// Asks to be scrolled into view when the keyboard comes up and whenever the row changes height.
private struct KeepsInView: ViewModifier {
    let isActive: Bool
    let reveal: () -> Void

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in revealSoon() }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in revealSoon() }
            #endif
    }

    private func revealSoon() {
        guard isActive else { return }
        Task {
            // The list has to take in the new height first.
            try? await Task.sleep(for: .milliseconds(50))
            reveal()
        }
    }
}
