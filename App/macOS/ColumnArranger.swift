import AppKit
import SwiftUI

/// Gives a board or calendar the room of the list *and* the detail column, and brings the detail column in
/// beside it when something is opened.
///
/// `NavigationSplitView` has no way to hide only its detail column, and changing the number of columns loses
/// the list, so this moves the divider of the split view underneath. It sits in the background of the middle column.
struct ColumnArranger: NSViewRepresentable {
    enum Mode: Equatable {
        /// List and detail, as usual.
        case list
        /// Only the middle column.
        case full
        /// The middle column wide, the detail narrow beside it. A note gets more room than a todo.
        case beside(wide: Bool)
    }

    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.reduceMotion = reduceMotion
        probe.mode = mode
    }

    final class Probe: NSView {
        var reduceMotion = false
        var mode = Mode.list {
            didSet {
                if mode != oldValue { arrangeSoon() }
            }
        }
        /// What the columns were last arranged for. Nil in a new window, which may come back as it was left:
        /// with the detail hidden, though it now shows a list.
        private var applied: Mode?
        /// Kept across launches, as the app may be quit while a board has the list's column.
        private var listWidth: CGFloat {
            get { UserDefaults.standard.object(forKey: "listColumnWidth") as? CGFloat ?? 340 }
            set { UserDefaults.standard.set(newValue, forKey: "listColumnWidth") }
        }
        private var boardWasLast: Bool {
            get { UserDefaults.standard.bool(forKey: "boardHadColumns") }
            set { UserDefaults.standard.set(newValue, forKey: "boardHadColumns") }
        }
        private var todoWidth: CGFloat = 380
        private var isWaiting = false
        /// The columns are still on their way. The next arrangement waits: interrupting a column that is being
        /// hidden leaves it at a width nobody chose.
        private var isMoving = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { arrangeSoon() }
        }

        /// After SwiftUI is done with this update: its own column widths come first.
        private func arrangeSoon() {
            guard !isWaiting else { return }
            isWaiting = true
            DispatchQueue.main.async { [weak self] in
                self?.isWaiting = false
                self?.arrange()
            }
        }

        private var splitController: NSSplitViewController? {
            var responder: NSResponder? = self
            while let r = responder {
                if let split = r as? NSSplitViewController { return split }
                responder = r.nextResponder
            }
            return nil
        }

        /// Keeps the widths the user gave the list and the todo beside a board.
        private func rememberWidths(_ split: NSSplitViewController) {
            guard !split.splitViewItems[2].isCollapsed else { return }
            let columns = split.splitView.arrangedSubviews
            switch applied {
            // What is visible of the list: its column reaches under the sidebar.
            case .list: listWidth = max(columns[1].frame.maxX - sidebarWidth(split), 260)
            case .beside(wide: false): todoWidth = max(columns[2].frame.width, 320)
            default: break
            }
        }

        private func sidebarWidth(_ split: NSSplitViewController) -> CGFloat {
            split.splitViewItems[0].isCollapsed ? 0 : split.splitView.arrangedSubviews[0].frame.maxX
        }

        private func arrange() {
            guard !isMoving, mode != applied, let split = splitController, split.splitViewItems.count >= 3 else { return }
            let view = split.splitView, detail = split.splitViewItems[2]
            // The window comes back with the columns it had. Those are the list's, unless a board had them last.
            if applied == nil, mode == .list, !detail.isCollapsed, !boardWasLast {
                applied = .list
                return
            }
            // A list that is removed while its column still moves crashes SwiftUI: AppKit resizes it "live" until the
            // move ends, and asks it for rows it no longer has. So only a board or calendar sees its column move, and
            // only in a visible window: in a hidden one, or with the display asleep, the move would not end.
            let isVisible = window?.occlusionState.contains(.visible) == true && CGDisplayIsAsleep(CGMainDisplayID()) == 0
            let animates = applied.map { $0 != .list } == true && mode != .list && !reduceMotion && isVisible
            rememberWidths(split)
            applied = mode
            boardWasLast = mode != .list
            let sidebar = sidebarWidth(split), width = view.bounds.width
            // Where the middle column ends. The board keeps enough room to be one in a small window, and so does the todo.
            let end: CGFloat? = switch mode {
            case .list: min(sidebar + listWidth, max(width - 300, sidebar + 260))
            case .beside(let wide): max(width - view.dividerThickness - (wide ? max(width * 0.45, 420) : todoWidth), sidebar + 400)
            case .full: nil
            }
            let hidesDetail = mode == .full
            guard animates else {
                detail.isCollapsed = hidesDetail
                if let end { view.setPosition(end, ofDividerAt: 1) }
                return
            }
            isMoving = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.allowsImplicitAnimation = true
                detail.animator().isCollapsed = hidesDetail
                if let end { view.setPosition(end, ofDividerAt: 1) }
                view.layoutSubtreeIfNeeded()
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isMoving = false
                    // Perhaps another layout was chosen meanwhile.
                    self.arrange()
                }
            }
        }
    }
}
