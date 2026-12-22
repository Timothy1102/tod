import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// Menu bar commands: New Note/Todo, Go to a list, Sync Now.
struct NotebookCommands: Commands {
    let model: AppModel
    @FocusedValue(\.shell) private var shell
    @FocusedValue(\.editor) private var editor

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note") { newNote() }
                .keyboardShortcut("n")
                .disabled(shell == nil || !model.hasFolder)
            Button("New Todo") { newTodo() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(shell == nil || !model.hasFolder)
        }
        CommandGroup(replacing: .importExport) {
            Button("Import Markdown Files…") { model.requestImport() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!model.hasFolder)
            Button("Export a Tidy Copy…") { model.requestTidyExport() }
                .disabled(!model.hasFolder)
        }
        CommandMenu("Go") {
            // In a note, the note's own Find (Edit ▸ Find) gets ⌘F first; everywhere else it searches everything.
            Button("Search Notes and Todos") { shell?.focusSearch += 1 }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(shell == nil || !model.hasFolder)
            Divider()
            ForEach(Array(SmartList.allCases.enumerated()), id: \.element) { i, list in
                Button(list.title) { go(.smart(list)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button("Today’s Note") { if let shell { model.openDailyNote(shell: shell) } }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(shell == nil || !model.hasFolder)
            Button("All Notes") { go(.allNotes) }
                .keyboardShortcut("0")
            Button("Templates") { go(.templates) }
            Button("Archive") { go(.archive) }
            Button("Recently Deleted") { go(.trash) }
        }
        CommandGroup(replacing: .textFormatting) {}
        CommandMenu("Format") {
            let off = editor?.isFocused != true
            Group {
                Button("Title") { editor?.setBlock(.heading(1)) }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Heading") { editor?.setBlock(.heading(2)) }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("Subheading") { editor?.setBlock(.heading(3)) }.keyboardShortcut("3", modifiers: [.command, .option])
                Button("Body") { editor?.setBlock(.paragraph) }.keyboardShortcut("0", modifiers: [.command, .option])
                Divider()
                Button("Bulleted List") { editor?.setBlock(.bullet) }.keyboardShortcut("7", modifiers: [.command, .shift])
                Button("Numbered List") { editor?.setBlock(.numbered) }.keyboardShortcut("9", modifiers: [.command, .shift])
                Button("Checklist") { editor?.setBlock(.checklist(checked: false)) }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Quote") { editor?.setBlock(.quote) }
                Button("Code Block") { editor?.setBlock(.code(language: "")) }
                Button("Divider") { editor?.insertDivider() }
                Divider()
                Button("Indent") { editor?.indent() }.keyboardShortcut("]")
                Button("Outdent") { editor?.outdent() }.keyboardShortcut("[")
            }
            .disabled(off)
            Divider()
            Group {
                Button("Bold") { editor?.toggle(.bold) }.keyboardShortcut("b")
                Button("Italic") { editor?.toggle(.italic) }.keyboardShortcut("i")
                Button("Underline") { editor?.toggle(.underline) }.keyboardShortcut("u")
                Button("Strikethrough") { editor?.toggle(.strikethrough) }.keyboardShortcut("x", modifiers: [.command, .shift])
                Button("Highlight") { editor?.toggle(.highlight) }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Code") { editor?.toggle(.code) }.keyboardShortcut("e")
                Button("Link…") { editor?.editLink() }.keyboardShortcut("k")
            }
            .disabled(off)
        }
        CommandMenu("Todo") {
            let todoID: String? = if case .todo(let id)? = shell?.detail { id } else { nil }
            Group {
                Button("Complete") { if let todoID { model.toggleDone(todoID, undoManager: undoManager) } }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Edit in List") { if let todoID { shell?.expandedTodo = todoID } }
                    .keyboardShortcut("e", modifiers: [.command, .option])
                Divider()
                Button("Start Today") { if let todoID { model.schedule(todoID, .today) } }
                    .keyboardShortcut("t")
                Button("Start Tomorrow") { if let todoID { model.schedule(todoID, .tomorrow) } }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Start This Weekend") { if let todoID { model.schedule(todoID, .weekend) } }
                Button("Start Next Week") { if let todoID { model.schedule(todoID, .nextWeek) } }
                Button("Someday") { if let todoID { model.schedule(todoID, .someday) } }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Clear Date") { if let todoID { model.schedule(todoID, .clear) } }
                Divider()
                Menu("Priority") {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Button(p.title) { if let todoID { model.update(Todo.self, id: todoID) { $0.priority = p } } }
                    }
                }
            }
            .disabled(todoID == nil || editor?.isFocused == true)
        }
        CommandGroup(after: .toolbar) {
            Button("Sync Now") { Task { await model.syncNow() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.hasFolder)
        }
    }

    /// The key window's undo manager, so ⌘Z can undo a completion made from the menu.
    private var undoManager: UndoManager? {
        #if os(macOS)
        NSApp.keyWindow?.undoManager
        #else
        nil
        #endif
    }

    private func go(_ selection: ListSelection) {
        guard let shell else { return }
        #if os(macOS)
        shell.selection = selection
        shell.detail = nil
        shell.searchText = ""
        #else
        let tab: PhoneTab = selection.showsTodos ? .todos : .notes
        shell.tab = tab
        shell.paths[tab] = [.list(selection)]
        #endif
    }

    private func newNote() {
        guard let shell else { return }
        #if os(iOS)
        if let id = model.createNote(in: nil) { shell.open(.note(id)) }
        return
        #endif
        let context = shell.selection
        let fits: Bool = switch context { case .allNotes, .folder, .tag: true; default: false }
        guard let id = model.createNote(in: fits ? context : nil) else { return }
        if !fits { shell.selection = .allNotes }
        shell.searchText = ""
        shell.detail = .note(id)
    }

    private func newTodo() {
        guard let shell else { return }
        #if os(iOS)
        shell.isQuickAddPresented = true
        return
        #endif
        let fits: Bool = switch shell.selection { case .smart(let l): l != .logbook; case .project, .tag: true; default: false }
        if !fits {
            shell.selection = .smart(.inbox)
            shell.detail = nil
        }
        shell.searchText = ""
        // Let a newly shown list appear before asking its field for focus.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            shell.focusNewTodo += 1
        }
    }
}
