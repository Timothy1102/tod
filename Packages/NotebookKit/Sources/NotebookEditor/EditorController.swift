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

    @ObservationIgnored weak var engine: EditorEngine?
    @ObservationIgnored var focusHandler: (() -> Void)?
    @ObservationIgnored var flushHandler: (() -> Void)?

    public init() {}

    func refresh() {
        guard let engine else { return }
        let state = engine.selectionState
        if blockKind != state.block.kind { blockKind = state.block.kind }
        if marks != state.marks { marks = state.marks }
        let empty = engine.isEmpty
        if isEmpty != empty { isEmpty = empty }
    }

    public func toggle(_ mark: InlineMarks) { engine?.toggle(mark) }
    /// Applying the kind the selection already has turns lists back into body text.
    public func setBlock(_ kind: Block.Kind) { engine?.setBlock(kind) }
    public func indent() { engine?.indent(by: 1) }
    public func outdent() { engine?.indent(by: -1) }
    public func insertDivider() { engine?.insertDivider() }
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

/// Connects the engine to the stored Markdown: saves after a short pause in typing, and
/// adopts changes made elsewhere (sync) unless there is unsaved typing, which then wins.
/// The same rules as the plain-text `DraftText` field of Phase 2.
@MainActor
final class EditorSession {
    let engine: EditorEngine
    var onCommit: (String) -> Void = { _ in }
    private var base: String?
    private var recentCommits: [String] = []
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
        recentCommits = Array((recentCommits + [md]).suffix(4))
        onCommit(md)
    }

    /// The stored Markdown, from SwiftUI.
    func update(markdown: String) {
        guard let base else {
            engine.load(markdown)
            self.base = markdown
            return
        }
        if markdown == base || recentCommits.contains(markdown) { return }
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
    let controller: EditorController
    let onCommit: (String) -> Void
    @Environment(\.scenePhase) private var scenePhase

    /// - Parameters:
    ///   - markdown: the stored note body.
    ///   - onCommit: called with the new Markdown after a short pause in typing.
    public init(markdown: String, controller: EditorController, onCommit: @escaping (String) -> Void) {
        self.markdown = markdown
        self.controller = controller
        self.onCommit = onCommit
    }

    public var body: some View {
        PlatformTextEditor(markdown: markdown, controller: controller, onCommit: onCommit)
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { controller.flush() }
            }
    }
}
