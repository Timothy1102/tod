import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The backgrounds of the app: neutral greys with a little of the accent colour mixed in, so they belong
/// together with it. With the violet they are the dark and light of the app icon. The `system` accent keeps
/// the system's plain greys.
struct Surfaces {
    /// Behind lists, forms, boards and calendars.
    let canvas: Color
    /// Rows and cards, which lie on the canvas.
    let card: Color
    /// Behind the text of a note: white, or the canvas in the dark.
    let page: Color
    /// A column of a board.
    let lane: Color
    /// Quiet capsules and fields.
    let fill: Color

    init(_ choice: AccentChoice) {
        guard choice != .system, let accent = choice.color else {
            #if os(macOS)
            canvas = Color(nsColor: .windowBackgroundColor)
            card = Self.mixed(light: Tone(1), dark: Tone(0.19))
            page = Color(nsColor: .textBackgroundColor)
            #else
            canvas = Color(uiColor: .systemGroupedBackground)
            card = Color(uiColor: .secondarySystemGroupedBackground)
            page = Color(uiColor: .systemBackground)
            #endif
            lane = .primary.opacity(0.05)
            fill = .primary.opacity(0.07)
            return
        }
        var light = EnvironmentValues(), dark = EnvironmentValues()
        light.colorScheme = .light
        dark.colorScheme = .dark
        let onLight = accent.resolve(in: light), onDark = accent.resolve(in: dark)
        let canvasDark = Tone(0, onDark, 0.075), canvasRaised = Tone(0.07, onDark, 0.07)
        canvas = Self.mixed(light: Tone(1, onLight, 0.055), dark: canvasDark, raised: canvasRaised)
        card = Self.mixed(light: Tone(1), dark: Tone(0.07, onDark, 0.08), raised: Tone(0.125, onDark, 0.09))
        page = Self.mixed(light: Tone(1), dark: canvasDark, raised: canvasRaised)
        lane = accent.opacity(0.07)
        fill = accent.opacity(0.1)
    }

    /// A grey with a share of a colour in it. Plain numbers, because SwiftUI resolves colours on any thread.
    private struct Tone: Sendable {
        let red, green, blue: CGFloat

        init(_ grey: CGFloat, _ color: Color.Resolved? = nil, _ share: CGFloat = 0) {
            func mix(_ c: Float?) -> CGFloat { grey * (1 - share) + CGFloat(c ?? 0) * share }
            (red, green, blue) = (mix(color?.red), mix(color?.green), mix(color?.blue))
        }
    }

    /// `raised` is dark mode in a sheet on iPhone, which is lighter than the screen below it, and in every Mac window.
    /// Nonisolated on purpose: a provider written in main-actor code would trap when SwiftUI calls it off the main thread.
    nonisolated private static func mixed(light: Tone, dark: Tone, raised: Tone? = nil) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            let t = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? raised ?? dark : light
            return NSColor(srgbRed: t.red, green: t.green, blue: t.blue, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { @Sendable traits in
            let t = traits.userInterfaceStyle != .dark ? light : traits.userInterfaceLevel == .elevated ? raised ?? dark : dark
            return UIColor(red: t.red, green: t.green, blue: t.blue, alpha: 1)
        })
        #endif
    }
}

/// A list on the app's canvas. Its rows keep the system's background: a colour of our own would switch off
/// the highlight of a row being pressed.
struct CardList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        List(content: content).modifier(OnCanvas())
    }
}

/// A form on the app's canvas.
struct CardForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form(content: content).modifier(OnCanvas())
    }
}

/// Puts the app's canvas behind a view, in place of a list's own background.
struct OnCanvas: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(model.appearance.surfaces.canvas, ignoresSafeAreaEdges: .all)
    }
}
