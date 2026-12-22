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
            Button("New Note") { shell?.newNote(model) }
                .keyboardShortcut("n")
                .disabled(shell == nil || !model.hasFolder)
            Button("New Todo") { shell?.newTodo() }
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
            #if os(macOS)
            Button("Command Palette…") { shell?.isPaletteShown.toggle() }
                .keyboardShortcut("k")
                .disabled(shell == nil || !model.hasFolder)
            #endif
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
                Button("Check or Uncheck") { editor?.toggleChecked() }.keyboardShortcut("u", modifiers: [.command, .shift])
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
                // On the Mac ⌘K is the command palette.
                #if os(macOS)
                Button("Link…") { editor?.editLink() }.keyboardShortcut("k", modifiers: [.command, .shift])
                #else
                Button("Link…") { editor?.editLink() }.keyboardShortcut("k")
                #endif
            }
            .disabled(off)
        }
        CommandMenu("Todo") {
            let todoID = shell?.currentTodo
            Group {
                Button("Complete") { if let todoID { model.toggleDone(todoID, undoManager: undoManager) } }
                    .keyboardShortcut(.return, modifiers: .command)
                Menu("Status") {
                    let set = { (s: TodoStatus) in if let todoID { model.setStatus(todoID, s, undoManager: undoManager) } }
                    Button("To Do") { set(.todo) }
                    Button("In Progress") { set(.inProgress) }.keyboardShortcut("p", modifiers: [.command, .option])
                    Button("Done") { set(.done) }
                    Button("Cancelled") { set(.cancelled) }
                }
                Button("Edit in List") {
                    guard let todoID else { return }
                    shell?.todoSheet = nil
                    shell?.expandedTodo = todoID
                }
                    .keyboardShortcut("e", modifiers: [.command, .option])
                    .disabled(shell?.visibleList.map { model.views[$0].layout != .list } == true)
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
                Menu("Deadline") {
                    DeadlineMenuItems(hasDeadline: true) { day in
                        if let todoID { model.moveDeadline(todoID, to: day, undoManager: undoManager) }
                    }
                }
                Divider()
                Menu("Repeat") {
                    ForEach(RepeatPreset.allCases) { preset in
                        Button(preset.label) { if let todoID { model.setRepeat(todoID, preset.rule) } }
                    }
                    Divider()
                    Button("Never") { if let todoID { model.setRepeat(todoID, nil) } }
                }
                Menu("Priority") {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Button(p.title) { if let todoID { model.update(Todo.self, id: todoID) { $0.priority = p } } }
                    }
                }
            }
            .disabled(todoID == nil || editor?.isFocused == true)
        }
        CommandGroup(after: .toolbar) {
            let list = shell?.visibleList
            ForEach(Array(TodoViewOptions.Layout.allCases.enumerated()), id: \.element) { i, layout in
                Toggle(isOn: Binding(
                    get: { list.map { $0.layouts.count > 1 && model.views[$0].layout == layout } ?? false },
                    set: { _ in if let list { model.views[list].layout = layout } }
                )) { Text(layout.commandTitle) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .control])
                    .disabled(list.map { $0.layouts.count < 2 || !$0.layouts.contains(layout) } ?? true)
            }
            Divider()
            #if os(macOS)
            Button("Bigger Note Text") { model.appearance.textSizeStep += 1 }
                .keyboardShortcut("+")
            Button("Smaller Note Text") { model.appearance.textSizeStep -= 1 }
                .keyboardShortcut("-")
            Button("Default Note Text Size") { model.appearance.textSizeStep = 0 }
                .disabled(model.appearance.textSizeStep == 0)
            Divider()
            #endif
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

    private func go(_ selection: ListSelection) { shell?.show(selection) }
}
