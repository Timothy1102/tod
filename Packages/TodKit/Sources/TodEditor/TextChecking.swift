#if os(macOS)
import AppKit
import Observation

/// Spelling and substitutions in notes: what Edit ▸ Spelling and Grammar and Edit ▸ Substitutions switch.
/// Every note's text view follows it, and it is remembered.
@MainActor
@Observable
public final class TextChecking {
    public static let shared = TextChecking()

    public enum Option: String, CaseIterable, Sendable {
        case spelling, grammar, correction, quotes, dashes, replacement
    }

    private var on: Set<Option> {
        didSet {
            for option in Option.allCases { UserDefaults.standard.set(on.contains(option), forKey: Self.key(option)) }
            for view in views.allObjects { apply(to: view) }
        }
    }
    @ObservationIgnored private let views = NSHashTable<NSTextView>.weakObjects()

    private static func key(_ option: Option) -> String { "textChecking.\(option.rawValue)" }

    private init() {
        // Until something is chosen here, notes do what System Settings ▸ Keyboard says.
        let usual: [Option: Bool] = [
            .spelling: true, .grammar: false,
            .correction: NSSpellChecker.isAutomaticSpellingCorrectionEnabled,
            .quotes: NSSpellChecker.isAutomaticQuoteSubstitutionEnabled,
            .dashes: NSSpellChecker.isAutomaticDashSubstitutionEnabled,
            .replacement: NSSpellChecker.isAutomaticTextReplacementEnabled,
        ]
        on = Set(Option.allCases.filter { UserDefaults.standard.object(forKey: Self.key($0)) as? Bool ?? usual[$0] ?? false })
    }

    public subscript(_ option: Option) -> Bool {
        get { on.contains(option) }
        set { if newValue { on.insert(option) } else { on.remove(option) } }
    }

    func apply(to view: NSTextView) {
        views.add(view)
        view.isContinuousSpellCheckingEnabled = self[.spelling]
        view.isGrammarCheckingEnabled = self[.grammar]
        view.isAutomaticSpellingCorrectionEnabled = self[.correction]
        view.isAutomaticQuoteSubstitutionEnabled = self[.quotes]
        view.isAutomaticDashSubstitutionEnabled = self[.dashes]
        view.isAutomaticTextReplacementEnabled = self[.replacement]
    }
}
#endif
