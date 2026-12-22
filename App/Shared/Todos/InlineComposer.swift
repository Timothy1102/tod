import NotebookCore
import NotebookData
import SwiftUI

/// "Add Todo" in a board's column or on a day of the calendar: understands quick-add text, and gives the
/// todo what the place stands for. Return adds it and keeps the field open for the next one.
struct InlineComposer: View {
    let data: TodoScreenData
    /// The place already says which project it is for.
    var givesProject = false
    let place: (inout Todo) -> Void
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var title = ""
    @State private var notes = ""
    @State private var ignoring: Set<String> = []
    /// In an area a todo needs one of its projects.
    @State private var project: String?
    @FocusState private var focused: Field?

    private enum Field { case title, notes }

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(title)
        let shape = RoundedRectangle(cornerRadius: BoardStyle.corner)
        VStack(alignment: .leading, spacing: 8) {
            TextField("New todo", text: $title)
                .textFieldStyle(.plain)
                .focused($focused, equals: .title)
                .submitLabel(.done)
                .onSubmit { add(parse) }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
            TextField("Description", text: $notes, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .font(.callout)
                .focused($focused, equals: .notes)
                .onSubmit { add(parse) }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
            if !parse.tokens.isEmpty {
                QuickAddChips(result: parse) { ignoring.formUnion($0.map { $0.lowercased() }) }
            }
            if needsProject, parse.projectID == nil {
                Picker("Project", selection: $project) {
                    ForEach(data.areaProjects) { Text($0.title.orUntitled(String(localized: "Untitled Project"))).tag(Optional($0.recordID)) }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close).buttonStyle(.borderless)
                Button("Add") { add(parse) }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(model.appearance.surfaces.card, in: shape)
        .overlay(shape.strokeBorder(model.appearance.accentColor, lineWidth: 1.5))
        .onAppear {
            project = data.areaProjects.first?.recordID
            focused = .title
        }
        .onChange(of: title) { if title.isEmpty { ignoring = [] } }
        .onDisappear { shell.isComposing = false }
        .onChange(of: focused) { _, now in
            shell.isComposing = now != nil
            // Clicking elsewhere closes an empty composer.
            if now == nil && title.isEmpty && notes.isEmpty { close() }
        }
    }

    private var needsProject: Bool {
        guard case .area = data.selection else { return false }
        return !givesProject
    }

    private func add(_ parse: QuickAddResult) {
        let id = model.createTodo(title: title, in: data.selection, parse: parse, notes: notes, announces: shell.announcesAdded(to: data.selection)) { todo in
            data.fitQuickFilters(&todo)
            if needsProject, todo.project == nil { todo.project = project }
            place(&todo)
        }
        guard id != nil else { return close() }
        title = ""
        notes = ""
        ignoring = []
        focused = .title
    }
}
