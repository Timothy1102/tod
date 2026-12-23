import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// The menu bar: New Note/Todo, Find, Go to a list, Format, Todo, Help. Shown with their keys in `ShortcutsView` too.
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
        #if os(macOS)
        CommandGroup(after: .textEditing) { editingMenus }
        #endif
        CommandMenu("Go") {
            #if os(macOS)
            Button("Command Palette…") { shell?.isPaletteShown.toggle() }
                .keyboardShortcut("k")
                .disabled(shell == nil || !model.hasFolder)
            #endif
            // ⌘F does the same where no note is being edited: see Edit ▸ Find.
            Button("Search Notes and Todos") { shell?.focusSearch += 1 }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(shell == nil || !model.hasFolder)
            Divider()
            ForEach(Array(SmartList.allCases.enumerated()), id: \.element) { i, list in
                Button(list.title) { go(.smart(list)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            .disabled(shell == nil || !model.hasFolder)
            Divider()
            Button("Today’s Note") { if let shell { model.openDailyNote(shell: shell) } }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(shell == nil || !model.hasFolder)
            Group {
                Button("All Notes") { go(.allNotes) }
                    .keyboardShortcut("0")
                Button("Templates") { go(.templates) }
                Button("Archive") { go(.archive) }
                Button("Recently Deleted") { go(.trash) }
            }
            .disabled(shell == nil || !model.hasFolder)
        }
        // The system's own Format menu, with what a note can do instead of fonts.
        CommandGroup(replacing: .textFormatting) {
            let off = editor?.isFocused != true || editor?.isEditable != true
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
            let ids = shell?.targetTodos ?? []
            let single = ids.count == 1 ? ids.first : nil
            Group {
                Button("Open") { if let single { shell?.open(.todo(single)) } }
                    .keyboardShortcut("e", modifiers: [.command, .option])
                    .disabled(single == nil || shell?.openItem == single.map(DetailItem.todo))
                Button("Complete") { model.toggleDone(ids, undoManager: undoManager) }
                    .keyboardShortcut(.return, modifiers: .command)
                Menu("Status") {
                    let set = { (s: TodoStatus) in model.setStatus(ids, s, undoManager: undoManager) }
                    Button("To Do") { set(.todo) }
                    Button("In Progress") { set(.inProgress) }.keyboardShortcut("p", modifiers: [.command, .option])
                    Button("Done") { set(.done) }
                    Button("Cancelled") { set(.cancelled) }
                }
                Divider()
                Button("Start Today") { schedule(ids, .today) }
                    .keyboardShortcut("t")
                Button("Start Tomorrow") { schedule(ids, .tomorrow) }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Start This Weekend") { schedule(ids, .weekend) }
                Button("Start Next Week") { schedule(ids, .nextWeek) }
                Button("Someday") { schedule(ids, .someday) }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Pick a Date…") { if let anchor = ids.first { shell?.scheduling = .init(todos: ids, anchor: anchor) } }
                Button("Clear Date") { schedule(ids, .clear) }
                Menu("Deadline") {
                    DeadlineMenuItems(hasDeadline: true) { model.moveDeadline(ids, to: $0, undoManager: undoManager) }
                }
                Divider()
                Menu("Repeat") {
                    ForEach(RepeatPreset.allCases) { preset in
                        Button(preset.label) { if let single { model.setRepeat(single, preset.rule) } }
                    }
                    Divider()
                    Button("Never") { if let single { model.setRepeat(single, nil) } }
                }
                .disabled(single == nil)
                Menu("Priority") {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Button(p.title) { model.edit(ids, String(localized: "Change Priority"), undoManager) { $0.priority = p } }
                    }
                }
                Divider()
                Button("Duplicate Todo") { if let shell, let single { model.duplicateTodo(single, shell: shell, undoManager: undoManager) } }
                    .keyboardShortcut("d")
                    .disabled(single == nil)
                Button(ids.count > 1 ? "Delete Todos" : "Delete Todo") { delete(ids) }
                    .keyboardShortcut(.delete, modifiers: .command)
            }
            .disabled(ids.isEmpty || editor?.isFocused == true)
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
            Toggle("View Only", isOn: Binding(get: { editor?.isEditable == false }, set: { editor?.isEditable = !$0 }))
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(editor == nil)
            Button("Lock All Locked Notes") { model.closeLockedNotes() }
                .disabled(!model.store.vault.isOpen)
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
        #if os(macOS)
        CommandGroup(replacing: .help) {
            HelpButton()
        }
        #endif
    }

    #if os(macOS)
    /// What a text editor has in its Edit menu, for the note being edited.
    @ViewBuilder private var editingMenus: some View {
        let inNote = editor?.isFocused == true || editor?.isFinding == true
        Divider()
        Menu("Find") {
            // In a note it finds in the note; everywhere else it searches everything.
            Button("Find…") { if inNote { editor?.find(.show) } else { shell?.focusSearch += 1 } }
                .keyboardShortcut("f")
                .disabled(shell == nil || !model.hasFolder)
            Group {
                Button("Find and Replace…") { editor?.find(.replace) }
                    .disabled(editor?.isEditable != true)
                Button("Find Next") { editor?.find(.next) }.keyboardShortcut("g")
                Button("Find Previous") { editor?.find(.previous) }.keyboardShortcut("g", modifiers: [.command, .shift])
            }
            .disabled(!inNote)
        }
        Menu("Spelling and Grammar") {
            checkingToggle("Check Spelling While Typing", .spelling)
            checkingToggle("Check Grammar With Spelling", .grammar)
            checkingToggle("Correct Spelling Automatically", .correction)
        }
        Menu("Substitutions") {
            checkingToggle("Smart Quotes", .quotes)
            checkingToggle("Smart Dashes", .dashes)
            checkingToggle("Text Replacement", .replacement)
        }
    }

    private func checkingToggle(_ title: LocalizedStringKey, _ option: TextChecking.Option) -> some View {
        Toggle(title, isOn: Binding(get: { TextChecking.shared[option] }, set: { TextChecking.shared[option] = $0 }))
    }
    #endif

    private func schedule(_ ids: [String], _ when: ScheduleChoice) { model.schedule(ids, when, undoManager: undoManager) }

    private func delete(_ ids: [String]) {
        #if os(macOS)
        // While you type in a field, ⌘⌫ deletes the text before the cursor.
        if NSApp.isTyping {
            NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
            return
        }
        #endif
        let items = ids.map(DetailItem.todo)
        shell?.close(items)
        model.trash(items, undoManager: undoManager)
    }

    /// The key window's undo manager, so ⌘Z can undo what was done from the menu.
    private var undoManager: UndoManager? {
        #if os(macOS)
        NSApp.keyWindow?.undoManager
        #else
        nil
        #endif
    }

    private func go(_ selection: ListSelection) { shell?.show(selection) }
}
