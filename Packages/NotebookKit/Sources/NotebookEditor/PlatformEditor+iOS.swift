#if canImport(UIKit)
import NotebookCore
import PhotosUI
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

    // MARK: Text column

    /// The line being written keeps a little distance from the bar over the keyboard.
    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        super.scrollRectToVisible(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 16), animated: animated)
    }

    var editorStyle = EditorStyle()

    override func layoutSubviews() {
        let inset = editorStyle.horizontalInset(width: bounds.width)
        if textContainerInset.left != inset {
            textContainerInset.left = inset
            textContainerInset.right = inset
        }
        super.layoutSubviews()
    }

    // MARK: VoiceOver

    /// The box of a checklist line is drawn, not a view of its own, so it is changed with an action
    /// (VoiceOver's rotor ▸ Actions).
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let engine, !engine.isReadOnly, case .checklist(let checked) = engine.selectionState.block.kind else { return super.accessibilityCustomActions }
            let title = checked ? String(localized: "Uncheck this line") : String(localized: "Check off this line")
            return (super.accessibilityCustomActions ?? []) + [
                UIAccessibilityCustomAction(name: title) { [weak engine] _ in
                    engine?.toggleChecked()
                    UIAccessibility.post(notification: .announcement, argument: checked ? String(localized: "Not checked") : String(localized: "Checked"))
                    return true
                },
            ]
        }
        set { super.accessibilityCustomActions = newValue }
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
        if isEditable, let range = selectedTextRange { replace(range, withText: "") }
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        guard let engine else { return super.paste(sender) }
        let pb = UIPasteboard.general
        if let data = pb.data(forPasteboardType: Self.markdownType), let md = String(data: data, encoding: .utf8) {
            engine.insert(markdown: md, replacing: selectedRange)
        } else if pb.hasImages, !pb.hasStrings, controller?.storeAttachment != nil {
            // A copied picture becomes an image in the note (stored in attachments/), in its own format.
            let types: [(UTType, String)] = [(.heic, "heic"), (.jpeg, "jpg"), (.png, "png"), (.gif, "gif")]
            let images: [AttachmentInput] = pb.items.compactMap { item in
                for (type, ext) in types {
                    if let data = item[type.identifier] as? Data { return .data(data, fileExtension: ext, name: nil) }
                }
                if let image = item[UTType.image.identifier] as? UIImage ?? item.values.compactMap({ $0 as? UIImage }).first,
                   let data = image.jpegData(compressionQuality: 0.9) {
                    return .data(data, fileExtension: "jpg", name: nil)
                }
                return nil
            }
            controller?.insertAttachments(images)
        } else if let s = pb.string {
            engine.insert(plainText: s, replacing: selectedRange)
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)):
            return isEditable
        case #selector(paste(_:)):
            guard isEditable else { return false }
            return UIPasteboard.general.hasStrings || UIPasteboard.general.contains(pasteboardTypes: [Self.markdownType])
                || (UIPasteboard.general.hasImages && controller?.storeAttachment != nil)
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
    @objc func toggleChecked() { engine?.toggleChecked() }
    @objc func toggleChecklist() { engine?.setBlock(.checklist(checked: false)) }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdent)),
            UIKeyCommand(input: "]", modifierFlags: .command, action: #selector(indentList)),
            UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(outdent)),
            UIKeyCommand(input: "k", modifierFlags: .command, action: #selector(editLink)),
            UIKeyCommand(input: "x", modifierFlags: [.command, .shift], action: #selector(toggleStrikethrough)),
            UIKeyCommand(input: "l", modifierFlags: [.command, .shift], action: #selector(toggleChecklist)),
            UIKeyCommand(input: "u", modifierFlags: [.command, .shift], action: #selector(toggleChecked)),
        ]
    }
}

struct PlatformTextEditor: UIViewRepresentable {
    let markdown: String
    let style: EditorStyle
    let controller: EditorController
    let onCommit: (String) -> Void

    func makeCoordinator() -> EditorCoordinator { EditorCoordinator(controller: controller, style: style) }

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
final class EditorCoordinator: NSObject, UITextViewDelegate, NSTextStorageDelegate, NSTextLayoutManagerDelegate, UIGestureRecognizerDelegate,
    EditorPlatformCommands, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate, UIDocumentPickerDelegate {
    let controller: EditorController
    let engine: EditorEngine
    let session: EditorSession
    nonisolated(unsafe) private var metrics: EditorMetrics
    nonisolated let decorations = EditorDecorations()
    private weak var textView: EditorTextView?
    /// Shows the buttons that fit the line with the cursor in the bar over the keyboard.
    private var updateBar: (() -> Void)?
    private var keyboardBar: UIView?

    init(controller: EditorController, style: EditorStyle = EditorStyle()) {
        let theme = EditorTheme(style: style)
        self.controller = controller
        engine = EditorEngine(theme: theme)
        session = EditorSession(engine: engine)
        metrics = EditorMetrics(theme)
        super.init()
        controller.engine = engine
        engine.onStateChange = { [weak self] in
            self?.controller.refresh()
            self?.updateBar?()
        }
        engine.onTextChange = { [weak self] in self?.session.textChanged() }
        engine.onMakeTodo = { [weak self] anchor, title, checked in
            // The anchor is in the note before the todo points at it.
            self?.session.flush()
            self?.controller.makeTodo?(anchor, title, checked)
        }
        controller.flushHandler = { [weak self] in self?.session.flush() }
        controller.focusHandler = { [weak self] in _ = self?.textView?.becomeFirstResponder() }
        controller.editableHandler = { [weak self] in self?.setEditable($0) }
        controller.platformCommands = self
        controller.caretRectProvider = { [weak self] in self?.caretRect() }
        controller.decorationsHandler = { [weak self] anchors in
            self?.decorations.linkedAnchors = anchors
            self?.redrawDecorations()
        }
        decorations.linkedAnchors = controller.linkedAnchors
        if let resolve = controller.resolveAttachment { theme.images.setResolver(resolve) }
        if let open = controller.openAttachmentData { theme.images.setOpener(open) }
        theme.images.onChange = { [weak self] source in self?.engine.refreshAttachments(source: source) }
    }

    private func caretRect() -> CGRect? {
        guard let view = textView, let end = view.selectedTextRange?.end else { return nil }
        let r = view.caretRect(for: end)
        return r.offsetBy(dx: -view.contentOffset.x, dy: -view.contentOffset.y)
    }

    private func redrawDecorations() {
        guard let view = textView, let layout = view.textLayoutManager, let content = layout.textContentManager else { return }
        layout.invalidateLayout(for: content.documentRange)
        view.setNeedsLayout()
        view.setNeedsDisplay()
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
        view.editorStyle = engine.theme.style
        view.textContainerInset = UIEdgeInsets(top: 8, left: EditorStyle.margin, bottom: 60, right: EditorStyle.margin)
        view.accessibilityLabel = String(localized: "Note text")
        if engine.theme.style.accent != nil { view.tintColor = engine.theme.accent }
        view.linkTextAttributes = [.foregroundColor: engine.theme.accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        engine.defersAfterInput = true
        keyboardBar = makeAccessoryBar()
        setEditable(controller.isEditable)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    private func setEditable(_ on: Bool) {
        guard let view = textView else { return }
        // First, so the keyboard can still finish the word it is correcting.
        if !on { _ = view.resignFirstResponder() }
        engine.isReadOnly = !on
        // Undo would change the text too.
        if !on { view.undoManager?.removeAllActions() }
        view.isEditable = on
        // Text selected to copy it makes the view first responder, which would bring up the writing tools.
        view.inputAccessoryView = on ? keyboardBar : nil
        view.reloadInputViews()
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
        let engine = self.engine
        let controller = self.controller
        guard controller.isEditable else { return UIMenu(children: suggestedActions) }
        let makeTodo = UIAction(title: String(localized: "Make Todo"), image: UIImage(systemName: "checklist")) { _ in controller.makeTodoFromLine() }
        guard range.length > 0 else { return UIMenu(children: suggestedActions + (controller.makeTodo != nil ? [makeTodo] : [])) }
        let format = UIMenu(title: String(localized: "Format"), image: UIImage(systemName: "textformat"), children: [
            UIAction(title: String(localized: "Bold"), image: UIImage(systemName: "bold")) { _ in engine.toggle(.bold) },
            UIAction(title: String(localized: "Italic"), image: UIImage(systemName: "italic")) { _ in engine.toggle(.italic) },
            UIAction(title: String(localized: "Underline"), image: UIImage(systemName: "underline")) { _ in engine.toggle(.underline) },
            UIAction(title: String(localized: "Strikethrough"), image: UIImage(systemName: "strikethrough")) { _ in engine.toggle(.strikethrough) },
            UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { _ in engine.toggle(.highlight) },
            UIAction(title: String(localized: "Code"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in engine.toggle(.code) },
            UIAction(title: String(localized: "Link…"), image: UIImage(systemName: "link")) { _ in engine.editLink() },
        ])
        return UIMenu(children: suggestedActions + [format] + (controller.makeTodo != nil ? [makeTodo] : []))
    }

    // MARK: NSTextStorageDelegate

    nonisolated func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        MainActor.assumeIsolated { engine.storageWillProcessEditing(characters: editedMask.contains(.editedCharacters), range: editedRange, delta: delta) }
    }

    // MARK: NSTextLayoutManagerDelegate

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockLayoutFragment(textElement: textElement, range: textElement.elementRange)
        fragment.metrics = metrics
        fragment.decorations = decorations
        return fragment
    }

    // MARK: Taps: checkboxes, linked todos, links, images and files

    private enum TapTarget {
        case checkbox(Int)
        case link(EditorLink)
    }

    private func target(at recognizer: UIGestureRecognizer) -> TapTarget? {
        guard let view = textView, let layout = view.textLayoutManager else { return nil }
        var p = recognizer.location(in: view)
        p.x -= view.textContainerInset.left
        p.y -= view.textContainerInset.top
        if !engine.isReadOnly, let start = engine.checklistParagraph(at: p, layoutManager: layout) { return .checkbox(start) }
        if let anchor = engine.linkedTodoBadge(at: p, layoutManager: layout) { return .link(.todo(anchor: anchor)) }
        // Links and attachments open on a tap while not selecting text.
        if view.selectedRange.length == 0, let i = engine.characterIndex(at: p, layoutManager: layout), let link = engine.link(at: i) {
            return .link(link)
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        target(at: recognizer) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // The text view's own taps (moving the caret, showing the keyboard) wait for a checkbox tap to fail.
        other.view === textView && other is UITapGestureRecognizer
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        switch target(at: recognizer) {
        case .checkbox(let start):
            engine.toggleChecklistItem(atParagraphStart: start)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .link(let link):
            open(link)
        case nil:
            break
        }
    }

    private func open(_ link: EditorLink) {
        if let handler = controller.openLink {
            handler(link)
        } else if case .url(let url) = link {
            UIApplication.shared.open(url)
        }
    }

    // MARK: Keyboard bar

    private func makeAccessoryBar() -> UIView {
        let engine = self.engine
        let styles = UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Title"), image: UIImage(systemName: "textformat.size.larger")) { _ in engine.setBlock(.heading(1)) },
                UIAction(title: String(localized: "Heading"), image: UIImage(systemName: "textformat.size")) { _ in engine.setBlock(.heading(2)) },
                UIAction(title: String(localized: "Subheading"), image: UIImage(systemName: "textformat.size.smaller")) { _ in engine.setBlock(.heading(3)) },
                UIAction(title: String(localized: "Body"), image: UIImage(systemName: "text.alignleft")) { _ in engine.setBlock(.paragraph) },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Numbered List"), image: UIImage(systemName: "list.number")) { _ in engine.setBlock(.numbered) },
                UIAction(title: String(localized: "Quote"), image: UIImage(systemName: "text.quote")) { _ in engine.setBlock(.quote) },
                UIAction(title: String(localized: "Code Block"), image: UIImage(systemName: "curlybraces")) { _ in engine.setBlock(.code(language: "")) },
                UIAction(title: String(localized: "Divider"), image: UIImage(systemName: "minus")) { _ in engine.insertDivider() },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Bold"), image: UIImage(systemName: "bold")) { _ in engine.toggle(.bold) },
                UIAction(title: String(localized: "Italic"), image: UIImage(systemName: "italic")) { _ in engine.toggle(.italic) },
                UIAction(title: String(localized: "Underline"), image: UIImage(systemName: "underline")) { _ in engine.toggle(.underline) },
                UIAction(title: String(localized: "Strikethrough"), image: UIImage(systemName: "strikethrough")) { _ in engine.toggle(.strikethrough) },
                UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { _ in engine.toggle(.highlight) },
                UIAction(title: String(localized: "Inline Code"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in engine.toggle(.code) },
                UIAction(title: String(localized: "Link…"), image: UIImage(systemName: "link")) { _ in engine.editLink() },
            ]),
        ])
        let aa = KeyboardBar.button("textformat", String(localized: "Text Style"), menu: styles)

        // Built when opened, so it reflects what the app supports.
        let controller = self.controller
        let insert = KeyboardBar.button("plus.circle", String(localized: "Insert"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { completion in
                var items: [UIMenuElement] = []
                if controller.storeAttachment != nil {
                    items.append(UIAction(title: String(localized: "Photo Library"), image: UIImage(systemName: "photo.on.rectangle")) { _ in controller.choosePhotos() })
                    if controller.canTakePhoto {
                        items.append(UIAction(title: String(localized: "Take Photo"), image: UIImage(systemName: "camera")) { _ in controller.takePhoto() })
                    }
                    items.append(UIAction(title: String(localized: "Attach File"), image: UIImage(systemName: "paperclip")) { _ in controller.chooseFiles() })
                }
                items.append(UIAction(title: String(localized: "Link to Note"), image: UIImage(systemName: "link.badge.plus")) { _ in controller.startNoteLink() })
                if controller.makeTodo != nil {
                    items.append(UIAction(title: String(localized: "Make Todo from Line"), image: UIImage(systemName: "checklist")) { _ in controller.makeTodoFromLine() })
                }
                completion(items)
            },
        ]))

        let checklist = KeyboardBar.button("checklist", String(localized: "Checklist")) { engine.setBlock(.checklist(checked: false)) }
        let bullets = KeyboardBar.button("list.bullet", String(localized: "Bulleted List")) { engine.setBlock(.bullet) }
        let bold = KeyboardBar.button("bold", String(localized: "Bold")) { engine.toggle(.bold) }
        let italic = KeyboardBar.button("italic", String(localized: "Italic")) { engine.toggle(.italic) }
        let outdent = KeyboardBar.button("decrease.indent", String(localized: "Outdent")) { engine.indent(by: -1) }
        let indent = KeyboardBar.button("increase.indent", String(localized: "Indent")) { engine.indent(by: 1) }
        let bar = KeyboardBar(hide: KeyboardBar.button("keyboard.chevron.compact.down", String(localized: "Hide Keyboard")) { [weak self] in
            _ = self?.textView?.resignFirstResponder()
        })
        // In a list, moving a line in and out matters more; bold and italic are in the first menu too.
        let inText = [aa, bold, italic, checklist, bullets, insert], inList = [aa, outdent, indent, checklist, bullets, insert]
        updateBar = { [weak bar, weak engine] in
            guard let bar, let engine else { return }
            bar.show(engine.selectionState.block.kind.isList ? inList : inText)
        }
        bar.show(inText)
        return bar
    }

    // MARK: Pickers (EditorPlatformCommands)

    private var presenter: UIViewController? {
        var vc = textView?.window?.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        return vc
    }

    func find(_ action: EditorController.FindAction) {
        guard let find = textView?.findInteraction else { return }
        switch action {
        case .show: find.presentFindNavigator(showingReplace: false)
        case .replace: find.presentFindNavigator(showingReplace: true)
        case .next: find.findNext()
        case .previous: find.findPrevious()
        }
    }

    var isFinding: Bool { textView?.findInteraction?.isFindNavigatorVisible == true }

    var canTakePhoto: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func choosePhotos() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    func takePhoto() {
        guard canTakePhoto else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    func chooseFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let providers = results.map(\.itemProvider)
        Task { @MainActor [weak self] in
            var inputs: [AttachmentInput] = []
            for provider in providers {
                if let input = await Self.load(provider) { inputs.append(input) }
            }
            self?.controller.insertAttachments(inputs)
        }
    }

    /// An image from the photo library, in its own format (HEIC, JPEG, PNG, …).
    private static func load(_ provider: NSItemProvider) async -> AttachmentInput? {
        let type = provider.registeredContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
        let ext = type.preferredFilenameExtension ?? "jpg"
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in
                continuation.resume(returning: data.map { AttachmentInput.data($0, fileExtension: ext, name: nil) })
            }
        }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.85) {
            controller.insertAttachments([.data(data, fileExtension: "jpg", name: nil)])
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        self.controller.insertAttachments(urls.map { AttachmentInput.file($0) })
    }
}
#endif
