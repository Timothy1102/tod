import Foundation
import NotebookCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Sizes the layout fragments need, copied out of the (main-actor) theme so drawing can use them.
struct EditorMetrics: Sendable {
    var bodySize: CGFloat
    var indentStep: CGFloat
    var markerWidth: CGFloat
    var accent: PlatformColor

    @MainActor init(_ theme: EditorTheme) {
        bodySize = theme.bodySize
        indentStep = theme.indentStep
        markerWidth = theme.markerWidth
        accent = theme.accent
    }

    /// Gap between a list marker and the item's text.
    var markerGap: CGFloat { (bodySize * 0.4).rounded() }
}

/// Colours used when drawing decorations. Kept out of the main-actor theme for the same reason.
enum EditorPalette {
    #if canImport(UIKit)
    static var text: UIColor { .label }
    static var secondary: UIColor { .secondaryLabel }
    static var tertiary: UIColor { .tertiaryLabel }
    static var codeFill: UIColor { .secondarySystemFill }
    static var separator: UIColor { .separator }
    #else
    static var text: NSColor { .labelColor }
    static var secondary: NSColor { .secondaryLabelColor }
    static var tertiary: NSColor { .tertiaryLabelColor }
    static var codeFill: NSColor { .quaternaryLabelColor.withAlphaComponent(0.12) }
    static var separator: NSColor { .separatorColor }
    #endif
}

/// One paragraph's layout. Draws what the block kind implies (list markers, checkboxes, the
/// quote bar, code background, divider line) around the text TextKit lays out.
final class BlockLayoutFragment: NSTextLayoutFragment, @unchecked Sendable {
    var metrics: EditorMetrics?
    var decorations: EditorDecorations?

    private var paragraphText: NSAttributedString? { (textElement as? NSTextParagraph)?.attributedString }

    var block: BlockStyle {
        guard let s = paragraphText, s.length > 0 else { return .paragraph }
        return s.renderBlock(at: s.length - 1)
    }

    private var bodyFont: PlatformFont {
        if let s = paragraphText, s.length > 0, let f = s.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont { return f }
        return PlatformFont.systemFont(ofSize: metrics?.bodySize ?? 14)
    }

    private var containerWidth: CGFloat {
        let w = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
        return w > 0 && w < 100_000 ? w : layoutFragmentFrame.width
    }

    /// The fragment's frame starts where its text starts (after list and quote indents), so
    /// decorations placed from the container's left edge are shifted by this much.
    private var originX: CGFloat { layoutFragmentFrame.minX }

    /// The text lines' vertical extent across the container's full width, in fragment coordinates.
    private var linesBounds: CGRect {
        var lines = textLineFragments
        // The last paragraph also holds the empty line after the text's final "\n", which is not part of the block.
        if lines.count > 1, lines.last?.characterRange.length == 0 { lines.removeLast() }
        guard let first = lines.first, let last = lines.last else { return .zero }
        return CGRect(x: -originX, y: first.typographicBounds.minY, width: containerWidth, height: last.typographicBounds.maxY - first.typographicBounds.minY)
    }

    private var firstBaseline: CGFloat {
        guard let first = textLineFragments.first else { return bodyFont.ascender }
        return first.typographicBounds.minY + first.glyphOrigin.y
    }

    override var renderingSurfaceBounds: CGRect {
        let base = super.renderingSurfaceBounds
        let extra = CGRect(x: -originX, y: min(base.minY, -6), width: containerWidth, height: max(base.maxY, layoutFragmentFrame.height) + 12)
        return base.union(extra)
    }

    /// The checkbox of a checklist item, in fragment coordinates.
    func checkboxRect() -> CGRect? {
        guard let metrics, case .checklist = block.kind else { return nil }
        let font = bodyFont
        let size = (font.pointSize * 1.2).rounded()
        let left = CGFloat(block.indent) * metrics.indentStep - originX
        let x = left + (metrics.markerWidth - metrics.markerGap - size) / 2 + metrics.markerGap / 4
        let midY = firstBaseline - font.xHeight / 2
        return CGRect(x: x, y: (midY - size / 2).rounded(), width: size, height: size)
    }

    /// The "open todo" badge after the text of a line linked to a todo, in fragment coordinates.
    func badgeRect() -> CGRect? {
        guard let id = block.id, decorations?.linkedAnchors.contains(id) == true, let last = textLineFragments.last else { return nil }
        let font = bodyFont
        let size = (font.pointSize * 0.95).rounded()
        let range = last.characterRange
        let text = last.attributedString.string as NSString
        var end = range.upperBound
        if end > range.location, end <= text.length, text.character(at: end - 1) == EditorText.paragraphSeparatorUnit { end -= 1 }
        let textEnd = last.typographicBounds.minX + last.locationForCharacter(at: end).x
        let right = containerWidth - originX - size - 2
        let x = min(textEnd + (font.pointSize * 0.45).rounded(), right)
        let midY = last.typographicBounds.minY + last.glyphOrigin.y - font.xHeight / 2
        return CGRect(x: x, y: (midY - size / 2).rounded(), width: size, height: size)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawDecorations(at: point, in: context)
        super.draw(at: point, in: context)
        if let badge = badgeRect()?.offsetBy(dx: point.x, dy: point.y) {
            context.saveGState()
            withPlatformContext(context) {
                AttachmentDrawing.symbol("arrow.up.right.circle.fill", pointSize: badge.height * 0.85, color: (metrics?.accent ?? .systemBlue).withAlphaComponent(0.8))?
                    .draw(in: badge)
            }
            context.restoreGState()
        }
    }

    private func drawDecorations(at point: CGPoint, in context: CGContext) {
        guard let metrics else { return }
        let block = self.block
        context.saveGState()
        defer { context.restoreGState() }
        withPlatformContext(context) {
            switch block.kind {
            case .code:
                // One paragraph per code line: lines in the middle fill their whole height so
                // the block's background is continuous; the first and last are rounded.
                let shape = paragraphText.flatMap { $0.length > 0 ? $0.attribute(.nbCodeShape, at: 0, effectiveRange: nil) as? Int : nil } ?? CodeShape.single
                let lines = linesBounds
                let top = shape & CodeShape.top != 0 ? lines.minY - 6 : min(lines.minY, 0)
                let bottom = shape & CodeShape.bottom != 0 ? lines.maxY + 6 : max(lines.maxY, layoutFragmentFrame.height)
                let r = CGRect(x: lines.minX + point.x, y: point.y + top, width: lines.width, height: bottom - top)
                let radius: CGFloat = 6
                let path = CGMutablePath()
                let tl = shape & CodeShape.top != 0 ? radius : 0
                let bl = shape & CodeShape.bottom != 0 ? radius : 0
                path.move(to: CGPoint(x: r.minX, y: r.minY + tl))
                if tl > 0 { path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + tl, y: r.minY), radius: tl) }
                path.addLine(to: CGPoint(x: r.maxX - tl, y: r.minY))
                if tl > 0 { path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + tl), radius: tl) }
                path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bl))
                if bl > 0 { path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - bl, y: r.maxY), radius: bl) }
                path.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
                if bl > 0 { path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bl), radius: bl) }
                path.closeSubpath()
                context.addPath(path)
                context.setFillColor(EditorPalette.codeFill.cgColor)
                context.fillPath()

            case .quote:
                let b = linesBounds
                let r = CGRect(x: point.x - originX + 1, y: point.y + b.minY, width: 3, height: b.height)
                context.setFillColor(EditorPalette.tertiary.cgColor)
                context.addPath(CGPath(roundedRect: r, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                context.fillPath()

            case .divider:
                let b = linesBounds
                let y = (point.y + b.midY).rounded() + 0.5
                context.setStrokeColor(EditorPalette.separator.cgColor)
                context.setLineWidth(1)
                context.move(to: CGPoint(x: point.x - originX, y: y))
                context.addLine(to: CGPoint(x: point.x - originX + containerWidth, y: y))
                context.strokePath()

            case .bullet:
                let glyphs = ["•", "◦", "▪︎"]
                let symbol = glyphs[block.indent % glyphs.count]
                let font = bodyFont
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: EditorPalette.text]
                let s = NSAttributedString(string: symbol, attributes: attrs)
                let size = s.size()
                let left = CGFloat(block.indent) * metrics.indentStep - originX
                let x = left + (metrics.markerWidth - metrics.markerGap - size.width) / 2 + metrics.markerGap / 4
                s.draw(at: CGPoint(x: point.x + x, y: point.y + firstBaseline - font.ascender))

            case .numbered:
                let number = paragraphText.flatMap { $0.length > 0 ? $0.attribute(.nbListNumber, at: $0.length - 1, effectiveRange: nil) as? Int : nil } ?? 1
                let font = bodyFont
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: PlatformFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular),
                    .foregroundColor: EditorPalette.secondary,
                ]
                let s = NSAttributedString(string: "\(number).", attributes: attrs)
                let size = s.size()
                let right = CGFloat(block.indent) * metrics.indentStep + metrics.markerWidth - metrics.markerGap - originX
                s.draw(at: CGPoint(x: point.x + right - size.width, y: point.y + firstBaseline - font.ascender))

            case .checklist(let checked):
                guard let rect = checkboxRect()?.offsetBy(dx: point.x, dy: point.y) else { return }
                drawCheckbox(in: rect, checked: checked)

            default:
                break
            }
        }
    }

    private func drawCheckbox(in rect: CGRect, checked: Bool) {
        let name = checked ? "checkmark.circle.fill" : "circle"
        let color = checked ? metrics?.accent ?? .systemBlue : EditorPalette.secondary
        #if canImport(UIKit)
        let config = UIImage.SymbolConfiguration(pointSize: rect.height * 0.92, weight: .regular)
        guard let image = UIImage(systemName: name, withConfiguration: config)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let s = image.size
        image.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
        #else
        let config = NSImage.SymbolConfiguration(pointSize: rect.height * 0.92, weight: .regular)
            // The tick, then the disc: one colour for both would hide the tick.
            .applying(.init(paletteColors: checked ? [.white, color] : [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let s = image.size
        image.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #endif
    }

    private func withPlatformContext(_ context: CGContext, _ body: () -> Void) {
        #if canImport(UIKit)
        UIGraphicsPushContext(context)
        body()
        UIGraphicsPopContext()
        #else
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
        #endif
    }
}
