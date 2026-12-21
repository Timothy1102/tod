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
        CommandMenu("Go") {
            ForEach(Array(SmartList.allCases.enumerated()), id: \.element) { i, list in
                Button(list.title) { go(.smart(list)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button("All Notes") { go(.allNotes) }
                .keyboardShortcut("0")
            Button("Recently Deleted") { go(.trash) }
        }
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
        CommandGroup(after: .toolbar) {
            Button("Sync Now") { Task { await model.syncNow() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.hasFolder)
        }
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
