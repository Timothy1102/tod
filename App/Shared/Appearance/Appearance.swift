import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The accent colours to choose from. `violet` is the app's own colour, from its icon, and the default;
/// `system` is the Mac's own accent colour, or blue on iPhone.
enum AccentChoice: String, CaseIterable, Identifiable {
    case violet, system, blue, indigo, purple, pink, red, orange, green, teal, graphite
    var id: String { rawValue }

    /// Nil follows the system.
    var color: Color? {
        switch self {
        case .violet: Color(.accent)
        #if os(macOS)
        case .system: nil
        #else
        // Said outright: without a tint, iOS would use the app's own accent colour.
        case .system: .blue
        #endif
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .green: .green
        case .teal: .teal
        case .graphite: .gray
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .violet: "Violet"
        case .system: "System"
        case .blue: "Blue"
        case .indigo: "Indigo"
        case .purple: "Purple"
        case .pink: "Pink"
        case .red: "Red"
        case .orange: "Orange"
        case .green: "Green"
        case .teal: "Teal"
        case .graphite: "Graphite"
        }
    }
}

/// How wide the text column of a note gets.
enum LineWidth: String, CaseIterable, Identifiable {
    case narrow, medium, wide, full
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .narrow: "Narrow"
        case .medium: "Medium"
        case .wide: "Wide"
        case .full: "Full Width"
        }
    }

    /// In points at the default text size; it grows and shrinks with the text, so a line keeps about as many words.
    var points: CGFloat? {
        switch self {
        case .narrow: 520
        case .medium: 680
        case .wide: 860
        case .full: nil
        }
    }
}

enum SchemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// How the app looks. The accent colour and the note font follow you to every device (`meta/settings.json`);
/// text size, line width and light or dark belong to this screen and stay on the device.
@MainActor
@Observable
final class Appearance {
    /// Synced: change them through `AppModel.setAccent` and `setNoteFont`.
    fileprivate(set) var accent: AccentChoice { didSet { if accent != oldValue { surfaces = Surfaces(accent) } } }
    fileprivate(set) var noteFont: EditorStyle.Design
    /// The backgrounds that go with the accent colour.
    private(set) var surfaces: Surfaces

    /// Steps above or below the default size.
    var textSizeStep: Int {
        didSet {
            let clamped = min(max(textSizeStep, Self.textSizeSteps.lowerBound), Self.textSizeSteps.upperBound)
            if clamped != textSizeStep { textSizeStep = clamped }
            defaults.set(textSizeStep, forKey: Keys.textSize)
        }
    }
    var lineWidth: LineWidth { didSet { defaults.set(lineWidth.rawValue, forKey: Keys.lineWidth) } }
    var scheme: SchemeChoice {
        didSet {
            defaults.set(scheme.rawValue, forKey: Keys.scheme)
            applyScheme()
        }
    }

    static let textSizeSteps = -3...10

    private enum Keys {
        // The synced choices are cached so the first frame has the right colour before the index is read.
        static let accent = "appearance.accentChoice", noteFont = "appearance.noteFont"
        static let textSize = "appearance.textSizeStep", lineWidth = "appearance.lineWidth", scheme = "appearance.scheme"
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let accent = AccentChoice(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .violet
        self.accent = accent
        surfaces = Surfaces(accent)
        noteFont = EditorStyle.Design(rawValue: defaults.string(forKey: Keys.noteFont) ?? "") ?? .system
        textSizeStep = defaults.integer(forKey: Keys.textSize)
        lineWidth = LineWidth(rawValue: defaults.string(forKey: Keys.lineWidth) ?? "") ?? .medium
        scheme = SchemeChoice(rawValue: defaults.string(forKey: Keys.scheme) ?? "") ?? .system
    }

    /// For places that need a colour rather than the inherited tint.
    var accentColor: Color { accent.color ?? .accentColor }

    /// Takes over the synced settings. A name this version doesn't know shows as the default and stays in the file.
    func adopt(_ settings: NotebookSettings?) {
        let newAccent = settings?.accent.flatMap(AccentChoice.init(rawValue:)) ?? .violet
        let newFont = settings?.noteFont.flatMap(EditorStyle.Design.init(rawValue:)) ?? .system
        if accent != newAccent { accent = newAccent }
        if noteFont != newFont { noteFont = newFont }
        defaults.set(accent.rawValue, forKey: Keys.accent)
        defaults.set(noteFont.rawValue, forKey: Keys.noteFont)
    }

    /// The note text's default size: 14 pt on the Mac, the Dynamic Type body size on iPhone.
    private static var defaultBodySize: CGFloat {
        #if os(macOS)
        14
        #else
        UIFont.preferredFont(forTextStyle: .body).pointSize
        #endif
    }

    var editorStyle: EditorStyle {
        let base = Self.defaultBodySize
        let size = max(base + CGFloat(textSizeStep), 9)
        return EditorStyle(design: noteFont, size: size, accent: accent.color,
                           maxLineWidth: lineWidth.points.map { ($0 * size / base).rounded() })
    }

    /// Light or dark for every window, sheets and panels included.
    func applyScheme() {
        #if os(macOS)
        NSApplication.shared.appearance = switch scheme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        #else
        let style: UIUserInterfaceStyle = switch scheme {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
        }
        #endif
    }
}

extension AppModel {
    func setAccent(_ choice: AccentChoice) {
        perform { try store.updateSettings { $0.accent = choice == .violet ? nil : choice.rawValue } }
        refreshAppearance()
    }

    func setNoteFont(_ design: EditorStyle.Design) {
        perform { try store.updateSettings { $0.noteFont = design == .system ? nil : design.rawValue } }
        refreshAppearance()
    }

    /// Reads the synced settings again (at launch, and after a sync pass changed the index).
    func refreshAppearance() {
        guard let settings = try? store.settings() else {
            // No record: nothing was ever chosen, or this is a new device that hasn't synced yet.
            if lastReport != nil { appearance.adopt(nil) }
            return
        }
        appearance.adopt(settings)
    }
}

/// The chosen accent colour, applied at the root of every window, panel and popover.
struct AppTint: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.tint(model.appearance.accent.color)
    }
}
