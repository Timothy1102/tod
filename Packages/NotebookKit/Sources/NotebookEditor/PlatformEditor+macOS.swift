#if os(macOS)
import AppKit
import NotebookCore
import SwiftUI
import UniformTypeIdentifiers

/// The Mac text view: a TextKit 2 `NSTextView` driven by `EditorEngine`.
final class EditorTextView: NSTextView, EditorHost {
    weak var engine: EditorEngine?
    weak var controller: EditorController?

    // MARK: EditorHost

    var hostStorage: NSTextStorage { textStorage ?? NSTextStorage() }
    var hostSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }
    var hostTypingAttributes: [NSAttributedString.Key: Any] {
        get { typingAttributes }
        set { typingAttributes = newValue }
    }
    var hostHasMarkedText: Bool { hasMarkedText() }
    var hostUndoManager: UndoManager? { undoManager }

    func hostReplace(_ range: NSRange, with text: NSAttributedString, selection: NSRange) {
        guard let storage = textStorage else { return }
        breakUndoCoalescing()
        if shouldChangeText(in: range, replacementString: text.string) {
            storage.replaceCharacters(in: range, with: text)
            didChangeText()
        }
        setSelectedRange(selection)
        scrollRangeToVisible(selection)
        breakUndoCoalescing()
    }

    func hostBeginEditing() {}
    func hostEndEditing() {}

    func hostSetAttributes(_ range: NSRange, from text: NSAttributedString) {
        guard let storage = textStorage else { return }
        let old = storage.attributedSubstring(from: range)
        storage.setAttributes(of: text, at: range.location)
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.hostSetAttributes(range, from: old)
                view.didChangeText()
            }
        }
    }

    func hostPromptForLink(current: String?, completion: @escaping @MainActor (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Link")
        let field = NSTextField(string: current ?? "")
        field.placeholderString = "https://"
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if current != nil { alert.addButton(withTitle: String(localized: "Remove Link")) }
        alert.window.initialFirstResponder = field
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn:
                let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                completion(text.isEmpty ? nil : text)
            case .alertThirdButtonReturn:
                completion("")
            default:
                completion(nil)
            }
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { handle(response) } }
        } else {
            handle(alert.runModal())
        }
    }

    // MARK: Text column

    var editorStyle = EditorStyle()

    override func setFrameSize(_ newSize: NSSize) {
        // Of the whole width: beside a scroll bar that is always there, the text would not line up with the title.
        let inset = editorStyle.horizontalInset(width: enclosingScrollView?.frame.width ?? newSize.width)
        if textContainerInset.width != inset { textContainerInset.width = inset }
        super.setFrameSize(newSize)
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

    // MARK: Checkboxes, linked todos, attachments

    override func mouseDown(with event: NSEvent) {
        if let engine, let layout = textLayoutManager {
            var p = convert(event.locationInWindow, from: nil)
            p.x -= textContainerOrigin.x
            p.y -= textContainerOrigin.y
            if isEditable, let start = engine.checklistParagraph(at: p, layoutManager: layout) {
                engine.toggleChecklistItem(atParagraphStart: start)
                return
            }
            if let anchor = engine.linkedTodoBadge(at: p, layoutManager: layout), let open = controller?.openLink {
                open(.todo(anchor: anchor))
                return
            }
            // A plain click puts the cursor into an address, to change it. In a note shown to read it opens it.
            if event.modifierFlags.contains(.command) || !isEditable, let i = engine.characterIndex(at: p, layoutManager: layout), let open = controller?.openLink,
               case .url(let url)? = engine.link(at: i) {
                open(.url(url))
                return
            }
            // Double-click an image or file to open it.
            if event.clickCount == 2, let i = engine.characterIndex(at: p, layoutManager: layout), let a = engine.attachment(at: i),
               let open = controller?.openLink {
                open(.attachment(a.source))
                return
            }
        }
        super.mouseDown(with: event)
    }

    // MARK: Dropping files and images

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        if isEditable, controller?.storeAttachment != nil { types += [.fileURL, .png, .tiff] }
        return types
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        if (sender.draggingSource as AnyObject?) !== self, let inputs = attachmentInputs(from: sender.draggingPasteboard), !inputs.isEmpty,
           let controller, controller.storeAttachment != nil {
            let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            setSelectedRange(engine?.clamped(NSRange(location: index, length: 0)) ?? NSRange(location: index, length: 0))
            controller.insertAttachments(inputs)
            return true
        }
        return super.performDragOperation(sender)
    }

    /// Files (from Finder) or a picture (copied from another app) on a pasteboard.
    func attachmentInputs(from pb: NSPasteboard) -> [AttachmentInput]? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { AttachmentInput.file($0) }
        }
        if pb.string(forType: .string) == nil {
            if let png = pb.data(forType: .png) { return [.data(png, fileExtension: "png", name: nil)] }
            if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                return [.data(png, fileExtension: "png", name: nil)]
            }
        }
        return nil
    }

    // MARK: Copy and paste (Markdown on the pasteboard, so formatting survives)

    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")

    override func copy(_ sender: Any?) {
        guard let engine, let copied = engine.copySelection() else { return super.copy(sender) }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.string, Self.markdownType], owner: nil)
        pb.setString(copied.plain, forType: .string)
        pb.setString(copied.markdown, forType: Self.markdownType)
    }

    override func cut(_ sender: Any?) {
        copy(sender)
        if isEditable { insertText("", replacementRange: selectedRange()) }
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        guard let engine else { return super.paste(sender) }
        let pb = NSPasteboard.general
        if let md = pb.string(forType: Self.markdownType) {
            engine.insert(markdown: md, replacing: selectedRange())
        } else if let controller, controller.storeAttachment != nil, let inputs = attachmentInputs(from: pb), !inputs.isEmpty {
            controller.insertAttachments(inputs)
        } else if let s = pb.string(forType: .string) {
            engine.insert(plainText: s, replacing: selectedRange())
        }
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard let engine, let s = NSPasteboard.general.string(forType: .string) else { return }
        engine.insert(plainText: s, replacing: selectedRange())
    }

    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    // MARK: Keys

    override func insertBacktab(_ sender: Any?) {
        engine?.indent(by: -1)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let engine else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (flags, key) {
        case ([.command], "b"): engine.toggle(.bold)
        case ([.command], "i"): engine.toggle(.italic)
        case ([.command], "u"): engine.toggle(.underline)
        // ⌘K is the command palette.
        case ([.command, .shift], "k"): engine.editLink()
        case ([.command], "]"): engine.indent(by: 1)
        case ([.command], "["): engine.indent(by: -1)
        case ([.command, .shift], "x"): engine.toggle(.strikethrough)
        case ([.command, .shift], "h"): engine.toggle(.highlight)
        case ([.command, .shift], "l"): engine.setBlock(.checklist(checked: false))
        case ([.command, .shift], "u"): engine.toggleChecked()
        case ([.command, .shift], "7"), ([.command, .shift], "&"): engine.setBlock(.bullet)
        case ([.command, .shift], "9"), ([.command, .shift], "("): engine.setBlock(.numbered)
        case ([.command, .option], "1"), ([.command, .option], "¡"): engine.setBlock(.heading(1))
        case ([.command, .option], "2"), ([.command, .option], "™"): engine.setBlock(.heading(2))
        case ([.command, .option], "3"), ([.command, .option], "£"): engine.setBlock(.heading(3))
        case ([.command, .option], "0"), ([.command, .option], "º"): engine.setBlock(.paragraph)
        case ([.command], "e"): engine.toggle(.code)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

struct PlatformTextEditor: NSViewRepresentable {
    let markdown: String
    let style: EditorStyle
    let controller: EditorController
    let onCommit: (String) -> Void

    func makeCoordinator() -> EditorCoordinator { EditorCoordinator(controller: controller, style: style) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = EditorTextView(usingTextLayoutManager: true)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = textView
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        context.coordinator.attach(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.session.onCommit = onCommit
        context.coordinator.session.update(markdown: markdown)
        context.coordinator.controller.refresh()
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: EditorCoordinator) {
        coordinator.session.flush()
    }
}

@MainActor
final class EditorCoordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSTextLayoutManagerDelegate, EditorPlatformCommands {
    let controller: EditorController
    let engine: EditorEngine
    let session: EditorSession
    nonisolated(unsafe) private var metrics: EditorMetrics
    nonisolated let decorations = EditorDecorations()
    private weak var textView: EditorTextView?

    init(controller: EditorController, style: EditorStyle = EditorStyle()) {
        let theme = EditorTheme(style: style)
        self.controller = controller
        engine = EditorEngine(theme: theme)
        session = EditorSession(engine: engine)
        metrics = EditorMetrics(theme)
        super.init()
        controller.engine = engine
        engine.onStateChange = { [weak self] in self?.controller.refresh() }
        engine.onTextChange = { [weak self] in self?.session.textChanged() }
        engine.onMakeTodo = { [weak self] anchor, title, checked in
            // The anchor is in the note before the todo points at it.
            self?.session.flush()
            self?.controller.makeTodo?(anchor, title, checked)
        }
        controller.flushHandler = { [weak self] in self?.session.flush() }
        controller.focusHandler = { [weak self] in
            guard let view = self?.textView else { return }
            view.window?.makeFirstResponder(view)
        }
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

    /// The caret in the scroll view's coordinates, top-left origin (SwiftUI's).
    private func caretRect() -> CGRect? {
        guard let view = textView, let scroll = view.enclosingScrollView, let window = view.window else { return nil }
        let screen = view.firstRect(forCharacterRange: NSRange(location: view.selectedRange().location, length: 0), actualRange: nil)
        guard screen != .zero else { return nil }
        let inWindow = window.convertFromScreen(screen)
        var r = scroll.convert(inWindow, from: nil)
        if !scroll.isFlipped { r.origin.y = scroll.bounds.height - r.maxY }
        return r
    }

    private func redrawDecorations() {
        guard let view = textView, let layout = view.textLayoutManager, let content = layout.textContentManager else { return }
        layout.invalidateLayout(for: content.documentRange)
        view.needsDisplay = true
    }

    // MARK: EditorPlatformCommands

    func find(_ action: EditorController.FindAction) {
        guard let textView else { return }
        // Text finder actions are told apart by the sender's tag.
        let sender = NSMenuItem()
        sender.tag = switch action {
        case .show: NSTextFinder.Action.showFindInterface.rawValue
        case .replace: NSTextFinder.Action.showReplaceInterface.rawValue
        case .next: NSTextFinder.Action.nextMatch.rawValue
        case .previous: NSTextFinder.Action.previousMatch.rawValue
        }
        textView.performTextFinderAction(sender)
    }

    var isFinding: Bool { textView?.enclosingScrollView?.isFindBarVisible == true }

    var canTakePhoto: Bool { false }
    func choosePhotos() { chooseFiles() }
    func takePhoto() {}

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose images or files to add to the note.")
        panel.prompt = String(localized: "Attach")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            self?.controller.insertAttachments(panel.urls.map { AttachmentInput.file($0) })
        }
        if let window = textView?.window {
            panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { finish(response) } }
        } else {
            finish(panel.runModal())
        }
    }

    func attach(_ view: EditorTextView) {
        textView = view
        view.engine = engine
        view.controller = controller
        engine.host = view
        view.delegate = self
        view.textStorage?.delegate = self
        view.textLayoutManager?.delegate = self

        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.usesFontPanel = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        TextChecking.shared.apply(to: view)
        view.editorStyle = engine.theme.style
        view.textContainerInset = NSSize(width: engine.theme.style.horizontalInset(width: view.frame.width), height: 10)
        view.setAccessibilityLabel(String(localized: "Note text"))
        view.insertionPointColor = engine.theme.accent
        view.textContainer?.lineFragmentPadding = 0
        view.linkTextAttributes = [.foregroundColor: engine.theme.accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        setEditable(controller.isEditable)
    }

    private func setEditable(_ on: Bool) {
        guard let view = textView else { return }
        if !on, view.hasMarkedText() { view.unmarkText() }
        engine.isReadOnly = !on
        // Undo would change the text too.
        if !on { view.undoManager?.removeAllActions() }
        view.isEditable = on
        view.isSelectable = true
    }

    // MARK: NSTextViewDelegate

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard let text else { return true }
        return engine.shouldChange(range, replacement: text)
    }

    func textDidChange(_ notification: Notification) {
        engine.didChangeText()
        session.textChanged()
        controller.refresh()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        engine.selectionDidChange()
    }

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
        // The selection stays between the sentinel and the final "\n" (see EditorAttributes.swift).
        textView.hasMarkedText() ? new : engine.clamped(new)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let open = controller.openLink, let target = engine.link(at: charIndex) else { return false }
        open(target)
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // While notes are suggested for a `[[`: arrows choose, Return or Tab links, Escape closes.
        let key: EditorController.SuggestionKey? = switch selector {
        case #selector(NSResponder.moveUp(_:)): .up
        case #selector(NSResponder.moveDown(_:)): .down
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): .accept
        case #selector(NSResponder.cancelOperation(_:)): .escape
        default: nil
        }
        if let key, controller.handleSuggestionKey(key) { return true }
        if selector == #selector(NSResponder.insertTab(_:)) {
            let p = engine.paragraph(at: textView.selectedRange().location)
            if engine.block(of: p).kind.isList {
                engine.indent(by: 1)
                return true
            }
        }
        if selector == #selector(NSResponder.insertBacktab(_:)) {
            engine.indent(by: -1)
            return true
        }
        return false
    }

    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard controller.isEditable else { return menu }
        let format = NSMenu(title: String(localized: "Format"))
        let engine = self.engine
        func add(_ title: String, _ action: @escaping @MainActor () -> Void) {
            format.addItem(ClosureMenuItem(title: title, action: action))
        }
        add(String(localized: "Bold")) { engine.toggle(.bold) }
        add(String(localized: "Italic")) { engine.toggle(.italic) }
        add(String(localized: "Underline")) { engine.toggle(.underline) }
        add(String(localized: "Strikethrough")) { engine.toggle(.strikethrough) }
        add(String(localized: "Highlight")) { engine.toggle(.highlight) }
        add(String(localized: "Code")) { engine.toggle(.code) }
        add(String(localized: "Link…")) { engine.editLink() }
        let item = NSMenuItem(title: String(localized: "Format"), action: nil, keyEquivalent: "")
        item.submenu = format
        var at = 0
        let controller = self.controller
        if controller.makeTodo != nil {
            menu.insertItem(ClosureMenuItem(title: String(localized: "Make Todo from Line")) { controller.makeTodoFromLine() }, at: at)
            at += 1
        }
        menu.insertItem(ClosureMenuItem(title: String(localized: "Link to Note…")) { controller.startNoteLink() }, at: at)
        at += 1
        if controller.storeAttachment != nil {
            menu.insertItem(ClosureMenuItem(title: String(localized: "Attach Image or File…")) { controller.chooseFiles() }, at: at)
            at += 1
        }
        menu.insertItem(.separator(), at: at)
        menu.insertItem(item, at: at + 1)
        menu.insertItem(.separator(), at: at + 2)
        return menu
    }

    // MARK: NSTextStorageDelegate

    nonisolated func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        MainActor.assumeIsolated { engine.storageWillProcessEditing(characters: editedMask.contains(.editedCharacters), range: editedRange, delta: delta) }
    }

    // MARK: NSTextLayoutManagerDelegate

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        let fragment = BlockLayoutFragment(textElement: textElement, range: textElement.elementRange)
        fragment.metrics = metrics
        fragment.decorations = decorations
        return fragment
    }
}

/// A menu item that runs a closure.
@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, action: @escaping @MainActor () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}
#endif
