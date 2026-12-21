#if canImport(UIKit)
import NotebookCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The iPhone/iPad text view: a TextKit 2 `UITextView` driven by `EditorEngine`.
final class EditorTextView: UITextView, EditorHost {
    weak var engine: EditorEngine?
    weak var controller: EditorController?

    // MARK: EditorHost

    var hostStorage: NSTextStorage { textStorage }
    var hostSelection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }
    var hostTypingAttributes: [NSAttributedString.Key: Any] {
        get { typingAttributes }
        set { typingAttributes = newValue }
    }
    var hostHasMarkedText: Bool { markedTextRange != nil }
    var hostUndoManager: UndoManager? { undoManager }

    func hostReplace(_ range: NSRange, with text: NSAttributedString, selection: NSRange) {
        hostBeginEditing()
        let old = textStorage.attributedSubstring(from: range)
        let oldSelection = selectedRange
        textStorage.replaceCharacters(in: range, with: text)
        selectedRange = selection
        hostEndEditing()
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.hostReplace(NSRange(location: range.location, length: text.length), with: old, selection: oldSelection)
                view.delegate?.textViewDidChange?(view)
            }
        }
        scrollRangeToVisible(selection)
    }

    private var editingDepth = 0

    /// The keyboard keeps its own copy of the text: tell it about changes it did not make, or
    /// autocorrect and capitalization work from a stale copy and replace the wrong characters.
    func hostBeginEditing() {
        editingDepth += 1
        guard editingDepth == 1 else { return }
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.textWillChange(self)
    }

    func hostEndEditing() {
        editingDepth -= 1
        guard editingDepth == 0 else { return }
        inputDelegate?.textDidChange(self)
        inputDelegate?.selectionDidChange(self)
    }

    func hostSetAttributes(_ range: NSRange, from text: NSAttributedString) {
        let old = textStorage.attributedSubstring(from: range)
        textStorage.setAttributes(of: text, at: range.location)
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.hostSetAttributes(range, from: old)
                view.delegate?.textViewDidChange?(view)
            }
        }
    }

    func hostPromptForLink(current: String?, completion: @escaping @MainActor (String?) -> Void) {
        let alert = UIAlertController(title: String(localized: "Link"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = current
            field.placeholder = "https://"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in completion(nil) })
        if current != nil {
            alert.addAction(UIAlertAction(title: String(localized: "Remove Link"), style: .destructive) { _ in completion("") })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Save"), style: .default) { [weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            completion(text.isEmpty ? nil : text)
        })
        var presenter = window?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        presenter?.present(alert, animated: true)
    }

    // MARK: Keyboard context

    /// The keyboard reads the text before the caret for capitalization and suggestions. The
    /// sentinel at the start (see EditorAttributes.swift) reads as a line break, so the start of
    /// a note counts as the start of a sentence. Same length, so offsets don't change.
    override func text(in range: UITextRange) -> String? {
        guard let text = super.text(in: range) else { return nil }
        return text.contains("\u{FEFF}") ? text.replacingOccurrences(of: "\u{FEFF}", with: "\n") : text
    }

    // MARK: Focus

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { controller?.isFocused = true }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { controller?.isFocused = false }
        return ok
    }

    // MARK: Copy and paste (Markdown on the pasteboard, so formatting survives)

    static let markdownType = "net.daringfireball.markdown"

    override func copy(_ sender: Any?) {
        guard let engine, let copied = engine.copySelection() else { return super.copy(sender) }
        UIPasteboard.general.items = [[
            UTType.utf8PlainText.identifier: copied.plain,
            Self.markdownType: copied.markdown,
        ]]
    }

    override func cut(_ sender: Any?) {
        copy(sender)
        if let range = selectedTextRange { replace(range, withText: "") }
    }

    override func paste(_ sender: Any?) {
        guard let engine else { return super.paste(sender) }
        let pb = UIPasteboard.general
        if let data = pb.data(forPasteboardType: Self.markdownType), let md = String(data: data, encoding: .utf8) {
            engine.insert(markdown: md, replacing: selectedRange)
        } else if let s = pb.string {
            engine.insert(plainText: s, replacing: selectedRange)
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)):
            return true
        case #selector(paste(_:)):
            return UIPasteboard.general.hasStrings || UIPasteboard.general.contains(pasteboardTypes: [Self.markdownType])
        default:
            return super.canPerformAction(action, withSender: sender)
        }
    }

    // MARK: Formatting keys

    override func toggleBoldface(_ sender: Any?) { engine?.toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { engine?.toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { engine?.toggle(.underline) }
    @objc func outdent() { engine?.indent(by: -1) }
    @objc func indentList() { engine?.indent(by: 1) }
    @objc func editLink() { engine?.editLink() }
    @objc func toggleStrikethrough() { engine?.toggle(.strikethrough) }
    @objc func toggleChecklist() { engine?.setBlock(.checklist(checked: false)) }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdent)),
            UIKeyCommand(input: "]", modifierFlags: .command, action: #selector(indentList)),
            UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(outdent)),
            UIKeyCommand(input: "k", modifierFlags: .command, action: #selector(editLink)),
            UIKeyCommand(input: "x", modifierFlags: [.command, .shift], action: #selector(toggleStrikethrough)),
            UIKeyCommand(input: "l", modifierFlags: [.command, .shift], action: #selector(toggleChecklist)),
        ]
    }
}

struct PlatformTextEditor: UIViewRepresentable {
    let markdown: String
    let controller: EditorController
    let onCommit: (String) -> Void

    func makeCoordinator() -> EditorCoordinator { EditorCoordinator(controller: controller) }

    func makeUIView(context: Context) -> EditorTextView {
        let view = EditorTextView(usingTextLayoutManager: true)
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: EditorTextView, context: Context) {
        context.coordinator.session.onCommit = onCommit
        context.coordinator.session.update(markdown: markdown)
        context.coordinator.controller.refresh()
    }

    static func dismantleUIView(_ view: EditorTextView, coordinator: EditorCoordinator) {
        coordinator.session.flush()
    }
}

@MainActor
final class EditorCoordinator: NSObject, UITextViewDelegate, NSTextStorageDelegate, NSTextLayoutManagerDelegate, UIGestureRecognizerDelegate {
    let controller: EditorController
    let engine: EditorEngine
    let session: EditorSession
    nonisolated(unsafe) private var metrics: EditorMetrics
    private weak var textView: EditorTextView?

    init(controller: EditorController) {
        let theme = EditorTheme()
        self.controller = controller
        engine = EditorEngine(theme: theme)
        session = EditorSession(engine: engine)
        metrics = EditorMetrics(theme)
        super.init()
        controller.engine = engine
        engine.onStateChange = { [weak self] in self?.controller.refresh() }
        engine.onTextChange = { [weak self] in self?.session.textChanged() }
        controller.flushHandler = { [weak self] in self?.session.flush() }
        controller.focusHandler = { [weak self] in _ = self?.textView?.becomeFirstResponder() }
    }

    func attach(_ view: EditorTextView) {
        textView = view
        view.engine = engine
        view.controller = controller
        engine.host = view
        view.delegate = self
        view.textStorage.delegate = self
        view.textLayoutManager?.delegate = self

        view.backgroundColor = .clear
        view.allowsEditingTextAttributes = false
        view.dataDetectorTypes = []
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: 8, left: 20, bottom: 60, right: 20)
        view.linkTextAttributes = [.foregroundColor: UIColor.tintColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
        engine.defersAfterInput = true
        view.inputAccessoryView = makeAccessoryBar()

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    // MARK: UITextViewDelegate

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        engine.shouldChange(range, replacement: text)
    }

    func textViewDidChange(_ textView: UITextView) {
        engine.didChangeText()
        session.textChanged()
        controller.refresh()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        engine.selectionDidChange()
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard range.length > 0 else { return UIMenu(children: suggestedActions) }
        let engine = self.engine
        let format = UIMenu(title: String(localized: "Format"), image: UIImage(systemName: "textformat"), children: [
            UIAction(title: String(localized: "Bold"), image: UIImage(systemName: "bold")) { _ in engine.toggle(.bold) },
            UIAction(title: String(localized: "Italic"), image: UIImage(systemName: "italic")) { _ in engine.toggle(.italic) },
            UIAction(title: String(localized: "Underline"), image: UIImage(systemName: "underline")) { _ in engine.toggle(.underline) },
            UIAction(title: String(localized: "Strikethrough"), image: UIImage(systemName: "strikethrough")) { _ in engine.toggle(.strikethrough) },
            UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { _ in engine.toggle(.highlight) },
            UIAction(title: String(localized: "Code"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in engine.toggle(.code) },
            UIAction(title: String(localized: "Link…"), image: UIImage(systemName: "link")) { _ in engine.editLink() },
        ])
        return UIMenu(children: suggestedActions + [format])
    }

    // MARK: NSTextStorageDelegate

    nonisolated func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        MainActor.assumeIsolated { engine.storageWillProcessEditing(characters: editedMask.contains(.editedCharacters), range: editedRange, delta: delta) }
    }

    // MARK: NSTextLayoutManagerDelegate

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockLayoutFragment(textElement: textElement, range: textElement.elementRange)
        fragment.metrics = metrics
        return fragment
    }

    // MARK: Checkboxes

    private func checkbox(at recognizer: UIGestureRecognizer) -> Int? {
        guard let view = textView, let layout = view.textLayoutManager else { return nil }
        var p = recognizer.location(in: view)
        p.x -= view.textContainerInset.left
        p.y -= view.textContainerInset.top
        return engine.checklistParagraph(at: p, layoutManager: layout)
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        checkbox(at: recognizer) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // The text view's own taps (moving the caret, showing the keyboard) wait for a checkbox tap to fail.
        other.view === textView && other is UITapGestureRecognizer
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let start = checkbox(at: recognizer) else { return }
        engine.toggleChecklistItem(atParagraphStart: start)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Keyboard bar

    private func makeAccessoryBar() -> UIView {
        let engine = self.engine
        func item(_ symbol: String, _ label: String, _ action: @escaping @MainActor () -> Void) -> UIBarButtonItem {
            let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
            item.accessibilityLabel = label
            return item
        }
        let styles = UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Title"), image: UIImage(systemName: "textformat.size.larger")) { _ in engine.setBlock(.heading(1)) },
                UIAction(title: String(localized: "Heading"), image: UIImage(systemName: "textformat.size")) { _ in engine.setBlock(.heading(2)) },
                UIAction(title: String(localized: "Subheading"), image: UIImage(systemName: "textformat.size.smaller")) { _ in engine.setBlock(.heading(3)) },
                UIAction(title: String(localized: "Body"), image: UIImage(systemName: "text.alignleft")) { _ in engine.setBlock(.paragraph) },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Quote"), image: UIImage(systemName: "text.quote")) { _ in engine.setBlock(.quote) },
                UIAction(title: String(localized: "Code Block"), image: UIImage(systemName: "curlybraces")) { _ in engine.setBlock(.code(language: "")) },
                UIAction(title: String(localized: "Divider"), image: UIImage(systemName: "minus")) { _ in engine.insertDivider() },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Underline"), image: UIImage(systemName: "underline")) { _ in engine.toggle(.underline) },
                UIAction(title: String(localized: "Strikethrough"), image: UIImage(systemName: "strikethrough")) { _ in engine.toggle(.strikethrough) },
                UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { _ in engine.toggle(.highlight) },
                UIAction(title: String(localized: "Inline Code"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in engine.toggle(.code) },
                UIAction(title: String(localized: "Link…"), image: UIImage(systemName: "link")) { _ in engine.editLink() },
            ]),
        ])
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat"), menu: styles)
        aa.accessibilityLabel = String(localized: "Text Style")

        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        toolbar.items = [
            aa,
            item("bold", String(localized: "Bold")) { engine.toggle(.bold) },
            item("italic", String(localized: "Italic")) { engine.toggle(.italic) },
            item("checklist", String(localized: "Checklist")) { engine.setBlock(.checklist(checked: false)) },
            item("list.bullet", String(localized: "Bulleted List")) { engine.setBlock(.bullet) },
            item("list.number", String(localized: "Numbered List")) { engine.setBlock(.numbered) },
            item("decrease.indent", String(localized: "Outdent")) { engine.indent(by: -1) },
            item("increase.indent", String(localized: "Indent")) { engine.indent(by: 1) },
            .flexibleSpace(),
            item("keyboard.chevron.compact.down", String(localized: "Hide Keyboard")) { [weak self] in _ = self?.textView?.resignFirstResponder() },
        ]
        toolbar.sizeToFit()
        return toolbar
    }
}
#endif
