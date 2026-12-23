import Foundation
import NotebookCore
import Observation
import SwiftUI

/// The editor's state and commands, for toolbars and menus outside the text view.
@MainActor
@Observable
public final class EditorController {
    /// Block kind at the caret.
    public private(set) var blockKind: Block.Kind = .paragraph
    /// Marks the next typed text gets, or all of the selection has.
    public private(set) var marks: InlineMarks = []
    public internal(set) var isFocused = false
    public private(set) var isEmpty = true
    /// False shows the note to read only: its text can be selected, copied and searched, and its links open, but
    /// nothing changes it. Changes made elsewhere (sync, a linked todo) still arrive.
    public var isEditable = true {
        didSet {
            guard isEditable != oldValue else { return }
            if !isEditable { dismissLinkSuggestions() }
            editableHandler?(isEditable)
            // What was typed last is saved, including a word the keyboard was still correcting or composing.
            if !isEditable { flush() }
        }
    }
    /// The text after a `[[` being typed: the app shows notes to link to while it is set.
    public private(set) var linkQuery: String?
    /// The notes offered for `linkQuery` (set by the app); arrow keys and Return pick one on the Mac.
    public var linkSuggestions: [LinkSuggestion] = [] {
        didSet { if selectedSuggestion >= linkSuggestions.count { selectedSuggestion = max(linkSuggestions.count - 1, 0) } }
    }
    public var selectedSuggestion = 0
    /// Where the caret is, in the editor view's coordinates (for placing the suggestions).
    public private(set) var caretRect: CGRect?

    // Set by the app.

    /// Where an attachment's file is (`../attachments/x.png` → a file URL in the sync folder).
    @ObservationIgnored public var resolveAttachment: (@Sendable (String) -> URL?)? {
        didSet { engine?.theme.images.setResolver(resolveAttachment ?? { _ in nil }) }
    }
    /// Decrypts the bytes of a locked note's image; ordinary ones come back as they are.
    @ObservationIgnored public var openAttachmentData: (@Sendable (Data) -> Data?)? {
        didSet { engine?.theme.images.setOpener(openAttachmentData ?? { $0 }) }
    }
    /// Stores an image or file in the sync folder and returns the block that shows it (nil if it failed).
    @ObservationIgnored public var storeAttachment: (@MainActor (AttachmentInput) async -> Block.Kind?)?
    /// A link, image, file or linked todo was clicked or tapped.
    @ObservationIgnored public var openLink: (@MainActor (EditorLink) -> Void)?
    /// "Make Todo" anchored a line: (anchor, title, checked). The note is saved before this is called.
    @ObservationIgnored public var makeTodo: (@MainActor (String, String, Bool) -> Void)?
    /// A suggestion was picked (Return on the Mac, or a click): the app links it (making the note first if new).
    @ObservationIgnored public var pickSuggestion: (@MainActor (LinkSuggestion) -> Void)?
    /// Anchors of lines that have a todo: they show a badge that opens it.
    public var linkedAnchors: Set<String> = [] {
        didSet { if linkedAnchors != oldValue { decorationsHandler?(linkedAnchors) } }
    }

    @ObservationIgnored weak var engine: EditorEngine?
    @ObservationIgnored var focusHandler: (() -> Void)?
    @ObservationIgnored var editableHandler: ((Bool) -> Void)?
    @ObservationIgnored var flushHandler: (() -> Void)?
    @ObservationIgnored var decorationsHandler: ((Set<String>) -> Void)?
    @ObservationIgnored var caretRectProvider: (() -> CGRect?)?
    @ObservationIgnored var platformCommands: EditorPlatformCommands?

    public init() {}

    // MARK: Find

    public enum FindAction { case show, replace, next, previous }

    /// Finds text in this note: `show` opens the Find bar.
    public func find(_ action: FindAction) { platformCommands?.find(action) }
    /// The Find bar is open, so the note keeps ⌘F though the cursor is in the bar.
    public var isFinding: Bool { platformCommands?.isFinding ?? false }

    func refresh() {
        guard let engine else { return }
        let state = engine.selectionState
        if blockKind != state.block.kind { blockKind = state.block.kind }
        if marks != state.marks { marks = state.marks }
        let empty = engine.isEmpty
        if isEmpty != empty { isEmpty = empty }
        let query = engine.linkQuery?.text
        if linkQuery != query {
            if query == nil || linkQuery == nil { selectedSuggestion = 0 }
            linkQuery = query
            if query == nil { linkSuggestions = [] }
        }
        if query != nil {
            let rect = caretRectProvider?()
            if rect != caretRect { caretRect = rect }
        }
    }

    // MARK: Phase 9: attachments, links, todos

    /// Stores the files or images and inserts them at the caret, each on its own line.
    public func insertAttachments(_ inputs: [AttachmentInput]) {
        guard isEditable, let storeAttachment, !inputs.isEmpty else { return }
        Task { @MainActor [weak self] in
            var kinds: [Block.Kind] = []
            for input in inputs {
                if let kind = await storeAttachment(input) { kinds.append(kind) }
            }
            self?.engine?.insertAttachments(kinds)
        }
    }

    /// Asks for files to attach (an open panel on the Mac, the document picker on iPhone).
    public func chooseFiles() { if isEditable { platformCommands?.chooseFiles() } }
    /// iPhone: pick photos from the library.
    public func choosePhotos() { if isEditable { platformCommands?.choosePhotos() } }
    /// iPhone: take a photo (when the device has a camera).
    public func takePhoto() { if isEditable { platformCommands?.takePhoto() } }
    public var canTakePhoto: Bool { platformCommands?.canTakePhoto ?? false }

    /// Types `[[`, which starts suggesting notes to link to.
    public func startNoteLink() { engine?.startNoteLink() }

    /// Replaces the `[[…` being typed with a link to the note.
    public func completeNoteLink(noteID: String, title: String) {
        engine?.completeNoteLink(noteID: noteID, title: title)
        linkSuggestions = []
    }

    public func dismissLinkSuggestions() { engine?.dismissLinkQuery() }

    /// Makes a todo of the line at the caret (or each line in the selection), linked both ways.
    public func makeTodoFromLine() { engine?.makeTodoFromLine() }

    /// Keyboard navigation of the suggestions (Mac). Returns whether the key was used.
    func handleSuggestionKey(_ key: SuggestionKey) -> Bool {
        guard linkQuery != nil else { return false }
        switch key {
        case .escape:
            dismissLinkSuggestions()
            return true
        case _ where linkSuggestions.isEmpty:
            return false
        case .up:
            selectedSuggestion = (selectedSuggestion - 1 + linkSuggestions.count) % linkSuggestions.count
        case .down:
            selectedSuggestion = (selectedSuggestion + 1) % linkSuggestions.count
        case .accept:
            pickSuggestion?(linkSuggestions[min(selectedSuggestion, linkSuggestions.count - 1)])
        }
        return true
    }

    enum SuggestionKey { case up, down, accept, escape }

    public func toggle(_ mark: InlineMarks) { engine?.toggle(mark) }
    /// Applying the kind the selection already has turns lists back into body text.
    public func setBlock(_ kind: Block.Kind) { engine?.setBlock(kind) }
    public func indent() { engine?.indent(by: 1) }
    public func outdent() { engine?.indent(by: -1) }
    public func insertDivider() { engine?.insertDivider() }
    /// Checks or unchecks the checklist items in the selection.
    public func toggleChecked() { engine?.toggleChecked() }
    public func editLink() { engine?.editLink() }
    public func focus() { focusHandler?() }
    /// Saves pending typing now instead of after the usual short pause.
    public func flush() { flushHandler?() }

    public func isActive(_ kind: Block.Kind) -> Bool {
        switch (blockKind, kind) {
        case (.checklist, .checklist), (.code, .code): true
        default: blockKind == kind
        }
    }
}

/// Platform pickers the controller can ask for.
@MainActor
protocol EditorPlatformCommands: AnyObject {
    func chooseFiles()
    func choosePhotos()
    func takePhoto()
    var canTakePhoto: Bool { get }
    func find(_ action: EditorController.FindAction)
    var isFinding: Bool { get }
}

/// Connects the engine to the stored Markdown: saves after a short pause in typing, and
/// adopts changes made elsewhere (sync) unless there is unsaved typing, which then wins.
/// The same rules as the plain-text `DraftText` field of Phase 2.
@MainActor
final class EditorSession {
    let engine: EditorEngine
    var onCommit: (String) -> Void = { _ in }
    private var base: String?
    private var dirty = false
    private var pending: Task<Void, Never>?

    static let saveDelay: Duration = .milliseconds(500)

    init(engine: EditorEngine) {
        self.engine = engine
    }

    func textChanged() {
        dirty = true
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        pending?.cancel()
        pending = nil
        guard dirty else { return }
        dirty = false
        let md = engine.markdown
        guard md != base else { return }
        base = md
        onCommit(md)
    }

    /// The stored Markdown, from SwiftUI.
    func update(markdown: String) {
        guard let base else {
            engine.load(markdown)
            self.base = markdown
            return
        }
        // Saves reach the store at once, so only the latest one can come back as an echo. Text equal to an
        // earlier save is a real change (a linked todo reopened, an undo elsewhere) and is adopted.
        if markdown == base { return }
        // Changed elsewhere. Adopt it unless there is unsaved typing.
        if !dirty, engine.markdown != markdown {
            engine.load(markdown)
        }
        self.base = markdown
    }
}

/// The rich text editor for a note body, as a SwiftUI view.
public struct NotebookTextEditor: View {
    let markdown: String
    let style: EditorStyle
    let controller: EditorController
    let onCommit: (String) -> Void
    @Environment(\.scenePhase) private var scenePhase

    /// - Parameters:
    ///   - markdown: the stored note body.
    ///   - style: how the text looks. A new style rebuilds the text view.
    ///   - onCommit: called with the new Markdown after a short pause in typing.
    public init(markdown: String, style: EditorStyle = EditorStyle(), controller: EditorController, onCommit: @escaping (String) -> Void) {
        self.markdown = markdown
        self.style = style
        self.controller = controller
        self.onCommit = onCommit
    }

    public var body: some View {
        PlatformTextEditor(markdown: markdown, style: style, controller: controller, onCommit: onCommit)
            .id(style)
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { controller.flush() }
            }
    }
}
