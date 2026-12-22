import SwiftUI

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// How the app wants notes to look. Presentation only: nothing here is stored in a note.
public struct EditorStyle: Hashable, Sendable {
    public enum Design: String, Hashable, Sendable, CaseIterable {
        /// San Francisco.
        case system
        /// New York.
        case serif
        /// SF Mono.
        case mono
        case rounded
    }

    public var design: Design
    /// Body text size in points.
    public var size: CGFloat
    /// Links, checked boxes and the caret; nil is the system's accent colour.
    public var accent: Color?
    /// The text column gets no wider than this and is centred; nil uses the whole width.
    public var maxLineWidth: CGFloat?

    public init(design: Design = .system, size: CGFloat = 14, accent: Color? = nil, maxLineWidth: CGFloat? = nil) {
        self.design = design
        self.size = size
        self.accent = accent
        self.maxLineWidth = maxLineWidth
    }

    /// Space on each side of the text column (more when the column is centred in a wider view).
    public static let margin: CGFloat = 20

    func horizontalInset(width: CGFloat) -> CGFloat {
        guard let maxLineWidth, width > 0 else { return Self.margin }
        return max(Self.margin, ((width - maxLineWidth) / 2).rounded(.down))
    }

    func font(ofSize size: CGFloat, weight: PlatformFont.Weight = .regular) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size, weight: weight)
        switch design {
        case .system: return base
        case .mono: return PlatformFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .serif: return Self.with(.serif, base)
        case .rounded: return Self.with(.rounded, base)
        }
    }

    #if canImport(UIKit)
    private static func with(_ design: UIFontDescriptor.SystemDesign, _ font: UIFont) -> UIFont {
        font.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
    }

    var accentColor: UIColor { accent.map { UIColor($0) } ?? .tintColor }
    #else
    private static func with(_ design: NSFontDescriptor.SystemDesign, _ font: NSFont) -> NSFont {
        font.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: font.pointSize) } ?? font
    }

    var accentColor: NSColor { accent.map { NSColor($0) } ?? .controlAccentColor }
    #endif
}

extension View {
    /// Lines a view above the editor up with its text column.
    public func editorColumn(_ style: EditorStyle) -> some View {
        frame(maxWidth: style.maxLineWidth.map { $0 + 2 * EditorStyle.margin } ?? .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
