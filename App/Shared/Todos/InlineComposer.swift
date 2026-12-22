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
    @Environment(\.colorScheme) private var scheme
    @State private var title = ""
    @State private var ignoring: Set<String> = []
    /// In an area a todo needs one of its projects.
    @State private var project: String?
    @FocusState private var focused: Bool

    var body: some View {
        let parse = model.quickAddParser(ignoring: ignoring).parse(title)
        let shape = RoundedRectangle(cornerRadius: BoardStyle.corner)
        VStack(alignment: .leading, spacing: 8) {
            TextField("New todo", text: $title)
                .textFieldStyle(.plain)
                .focused($focused)
                .submitLabel(.done)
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
        .background(BoardStyle.card(scheme), in: shape)
        .overlay(shape.strokeBorder(model.appearance.accentColor, lineWidth: 1.5))
        .onAppear {
            project = data.areaProjects.first?.recordID
            focused = true
        }
        .onChange(of: title) { if title.isEmpty { ignoring = [] } }
        .onDisappear { shell.isComposing = false }
        .onChange(of: focused) { _, now in
            shell.isComposing = now
            // Clicking elsewhere closes an empty field.
            if !now && title.isEmpty { close() }
        }
    }

    private var needsProject: Bool {
        guard case .area = data.selection else { return false }
        return !givesProject
    }

    private func add(_ parse: QuickAddResult) {
        let id = model.createTodo(title: title, in: data.selection, parse: parse) { todo in
            data.fitQuickFilters(&todo)
            if needsProject, todo.project == nil { todo.project = project }
            place(&todo)
        }
        guard id != nil else { return close() }
        title = ""
        ignoring = []
        focused = true
    }
}
