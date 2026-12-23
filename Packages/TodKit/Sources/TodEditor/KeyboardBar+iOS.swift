#if os(iOS)
import UIKit

/// The buttons over the keyboard: the writing tools side by side, and one apart that puts the keyboard away.
/// A `UIToolbar` folds the last buttons into a "…" menu on narrow phones, and those were the ones to insert
/// something and to hide the keyboard. Here all of them share the width.
final class KeyboardBar: UIView {
    /// Between the bar and what is above and below it, so it doesn't touch the line being written.
    private static let gap: CGFloat = 6
    private static let height: CGFloat = 44

    private let tools = UIStackView()

    init(hide: UIButton) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height + 2 * Self.gap))
        // With a hardware keyboard the bar is at the bottom of the screen, and grows by the room of the home indicator.
        autoresizingMask = .flexibleHeight
        tools.distribution = .fillEqually

        let toolsGlass = Self.glass(around: tools), hideGlass = Self.glass(around: hide)
        for view in [toolsGlass, hideGlass] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor, constant: Self.gap),
                view.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -Self.gap),
                view.heightAnchor.constraint(equalToConstant: Self.height),
            ])
        }
        NSLayoutConstraint.activate([
            toolsGlass.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 12),
            hideGlass.leadingAnchor.constraint(equalTo: toolsGlass.trailingAnchor, constant: 8),
            hideGlass.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -12),
            hideGlass.widthAnchor.constraint(equalToConstant: 52),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The height comes from the constraints.
    override var intrinsicContentSize: CGSize { .zero }

    func show(_ buttons: [UIButton]) {
        guard tools.arrangedSubviews != buttons else { return }
        tools.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.forEach(tools.addArrangedSubview)
    }

    private static func glass(around content: UIView) -> UIView {
        let effect = UIGlassEffect()
        effect.isInteractive = true
        let glass = UIVisualEffectView(effect: effect)
        glass.cornerConfiguration = .capsule()
        content.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            content.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -4),
        ])
        return glass
    }

    // MARK: Buttons

    static func button(_ symbol: String, _ label: String, _ action: @escaping @MainActor () -> Void) -> UIButton {
        let button = plain(symbol, label)
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    static func button(_ symbol: String, _ label: String, menu: UIMenu) -> UIButton {
        let button = plain(symbol, label)
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        return button
    }

    private static func plain(_ symbol: String, _ label: String) -> UIButton {
        var look = UIButton.Configuration.plain()
        // One size: the bar has no room to grow with the text size. Holding a button shows it large instead.
        look.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        look.baseForegroundColor = .label
        look.contentInsets = .zero
        let button = UIButton(configuration: look)
        button.accessibilityLabel = label
        button.showsLargeContentViewer = true
        button.largeContentTitle = label
        button.addInteraction(UILargeContentViewerInteraction())
        return button
    }
}
#endif
