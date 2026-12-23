import Foundation
import ImageIO
import NotebookCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// What the app hands the editor to add as an attachment.
public enum AttachmentInput: Sendable {
    /// Bytes (a pasted or photographed image). `name` is shown for files.
    case data(Data, fileExtension: String, name: String?)
    /// A file to copy in (dropped, picked, pasted from Finder).
    case file(URL)
}

/// Something the user clicked or tapped in a note.
public enum EditorLink: Equatable, Sendable {
    /// A link to another note (`../notes/<id>.md`).
    case note(String)
    /// A `[[Title]]` link.
    case wiki(String)
    /// A web or mail link.
    case url(URL)
    /// An image or file (its Markdown source).
    case attachment(String)
    /// The todo made from the line with this anchor.
    case todo(anchor: String)
}

/// A note offered while typing `[[`.
public struct LinkSuggestion: Identifiable, Equatable, Sendable {
    /// The note's ID, or nil for "make a new note with this title".
    public var noteID: String?
    public var title: String
    public var id: String { noteID ?? "new:" + title }

    public init(noteID: String?, title: String) {
        self.noteID = noteID
        self.title = title
    }
}

/// An image or file in the text: one U+FFFC character on a line of its own (see `Block.Kind.image`).
///
/// TextKit asks it for its size and picture; both come from `AttachmentImages`, which loads the file
/// in the background and asks for a new layout when it arrives.
final class NotebookAttachment: NSTextAttachment, @unchecked Sendable {
    let kind: Block.Kind
    let images: AttachmentImages

    init(kind: Block.Kind, images: AttachmentImages) {
        self.kind = kind
        self.images = images
        super.init(data: nil, ofType: nil)
        allowsTextAttachmentView = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var source: String {
        switch kind {
        case .image(let s, _), .file(let s, _): s
        default: ""
        }
    }

    override func viewProvider(for parentView: PlatformView?, location: any NSTextLocation, textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        nil
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?,
                                   proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let width = max(proposedLineFragment.width - 2, 40)
        switch kind {
        case .image:
            if let size = images.pointSize(for: source) {
                let w = min(size.width, width)
                let h = size.width > 0 ? (size.height * w / size.width).rounded() : 0
                // Very tall pictures are shown at most this high.
                let maxH: CGFloat = 900
                if h > maxH { return CGRect(x: 0, y: 0, width: (w * maxH / h).rounded(), height: maxH) }
                return CGRect(x: 0, y: 0, width: w.rounded(), height: max(h, 1))
            }
            return CGRect(x: 0, y: 0, width: min(width, 320), height: 72)
        default:
            return CGRect(x: 0, y: -12, width: min(width, 340), height: 48)
        }
    }

    override func image(for bounds: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?) -> PlatformImage? {
        switch kind {
        case .image(_, let alt):
            if let image = images.image(for: source) { return image }
            return AttachmentDrawing.placeholder(size: bounds.size, text: images.state(for: source).message(alt: alt))
        case .file(_, let name):
            return AttachmentDrawing.fileChip(size: bounds.size, name: name, accent: images.accent)
        default:
            return nil
        }
    }
}

#if canImport(UIKit)
typealias PlatformView = UIView
#else
typealias PlatformView = NSView
#endif

/// Loads attachment pictures off the main thread, keeps them, and reports when one arrives.
/// Files iCloud has not downloaded yet are asked for and tried again until they are here.
final class AttachmentImages: @unchecked Sendable {
    enum State: Equatable {
        case loading, downloading, loaded, missing

        func message(alt: String) -> String {
            switch self {
            case .loading, .loaded: String(localized: "Loading image…")
            case .downloading: String(localized: "Downloading image…")
            case .missing: alt.isEmpty ? String(localized: "Image not found") : String(localized: "Image not found: \(alt)")
            }
        }
    }

    private let lock = NSLock()
    private var images: [String: PlatformImage] = [:]
    private var states: [String: State] = [:]
    private var attempts: [String: Int] = [:]
    /// Where a source's file is (set by the app); nil for sources it can't resolve.
    private var resolve: @Sendable (String) -> URL? = { _ in nil }
    /// Decrypts the file of a locked note; nil if it can't be read.
    private var open: @Sendable (Data) -> Data? = { $0 }
    /// The colour of file icons (set once, before anything is drawn).
    nonisolated(unsafe) var accent: PlatformColor = .systemBlue
    /// Called on the main thread with a source whose picture (or state) changed.
    var onChange: (@MainActor (String) -> Void)?

    func setResolver(_ r: @escaping @Sendable (String) -> URL?) {
        lock.withLock {
            resolve = r
            // Sources that failed may resolve now.
            for (k, s) in states where s == .missing { states[k] = nil }
        }
    }

    func setOpener(_ o: @escaping @Sendable (Data) -> Data?) {
        lock.withLock {
            open = o
            for (k, s) in states where s == .missing { states[k] = nil }
        }
    }

    func image(for source: String) -> PlatformImage? {
        lock.withLock { images[source] } ?? { load(source); return nil }()
    }

    func pointSize(for source: String) -> CGSize? {
        if let image = lock.withLock({ images[source] }) { return image.size }
        load(source)
        return nil
    }

    func state(for source: String) -> State {
        lock.withLock { states[source] ?? .loading }
    }

    private func load(_ source: String) {
        let (url, start): (URL?, Bool) = lock.withLock {
            guard states[source] == nil else { return (nil, false) }
            states[source] = .loading
            return (resolve(source), true)
        }
        guard start else { return }
        guard let url else {
            // A web image: shown as a placeholder with its description (nothing is downloaded from the web).
            finish(source, image: nil, state: .missing)
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            self?.read(source, url)
        }
    }

    private func read(_ source: String, _ url: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path(percentEncoded: false)) {
            // An iCloud placeholder: ask for the file and look again shortly.
            let placeholder = url.deletingLastPathComponent().appending(path: "." + url.lastPathComponent + ".icloud")
            let tries = lock.withLock { () -> Int in attempts[source, default: 0] += 1; return attempts[source]! }
            if fm.fileExists(atPath: placeholder.path(percentEncoded: false)) || (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true,
               tries < 60 {
                try? fm.startDownloadingUbiquitousItem(at: url)
                finish(source, image: nil, state: .downloading)
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in self?.read(source, url) }
            } else {
                finish(source, image: nil, state: .missing)
            }
            return
        }
        var data: Data?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { u in
            data = try? Data(contentsOf: u)
        }
        let open = lock.withLock { self.open }
        guard let data = data.flatMap(open), let image = Self.decode(data) else {
            finish(source, image: nil, state: .missing)
            return
        }
        finish(source, image: image, state: .loaded)
    }

    private func finish(_ source: String, image: PlatformImage?, state: State) {
        lock.withLock {
            if let image { images[source] = image }
            states[source] = state
        }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onChange?(source) }
        }
    }

    /// Decoded at no more than 2400 pixels on the long side (plenty for any screen), oriented, at 2× scale.
    static func decode(_ data: Data) -> PlatformImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2400,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: cg, scale: 2, orientation: .up)
        #else
        return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2))
        #endif
    }
}

/// Pictures for attachments that are not (yet) an image: a placeholder box and the file chip.
enum AttachmentDrawing {
    static func placeholder(size: CGSize, text: String) -> PlatformImage {
        draw(size) { rect in
            let path = bezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), radius: 8)
            EditorPalette.codeFill.setFill()
            path.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: PlatformFont.systemFont(ofSize: 13),
                .foregroundColor: EditorPalette.secondary,
            ]
            let s = NSAttributedString(string: text, attributes: attrs)
            let ts = s.boundingRect(with: CGSize(width: rect.width - 20, height: rect.height), options: [.usesLineFragmentOrigin], context: nil)
            s.draw(with: CGRect(x: (rect.width - ts.width) / 2, y: (rect.height - ts.height) / 2, width: ts.width, height: ts.height),
                   options: [.usesLineFragmentOrigin], context: nil)
        }
    }

    static func fileChip(size: CGSize, name: String, accent: PlatformColor) -> PlatformImage {
        draw(size) { rect in
            let path = bezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), radius: 10)
            EditorPalette.codeFill.setFill()
            path.fill()
            let iconSize: CGFloat = 22
            let iconRect = CGRect(x: 12, y: (rect.height - iconSize) / 2, width: iconSize, height: iconSize)
            symbol(symbolName(for: name), pointSize: 18, color: accent)?.draw(in: iconRect)
            let ext = (name as NSString).pathExtension.uppercased()
            let title = NSAttributedString(string: name, attributes: [
                .font: PlatformFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: EditorPalette.text,
            ])
            let sub = NSAttributedString(string: ext.isEmpty ? String(localized: "File") : String(localized: "\(ext) file"), attributes: [
                .font: PlatformFont.systemFont(ofSize: 11), .foregroundColor: EditorPalette.secondary,
            ])
            let x = iconRect.maxX + 10, w = rect.width - x - 12
            title.draw(with: CGRect(x: x, y: 7, width: w, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            sub.draw(with: CGRect(x: x, y: 26, width: w, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }

    static func symbolName(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "txt", "md", "rtf": "doc.text"
        case "zip", "gz", "tar": "doc.zipper"
        case "mp3", "m4a", "wav", "aac": "waveform"
        case "mov", "mp4", "m4v": "film"
        case "key", "ppt", "pptx": "rectangle.on.rectangle"
        case "numbers", "xls", "xlsx", "csv": "tablecells"
        default: "doc"
        }
    }

    static func symbol(_ name: String, pointSize: CGFloat, color: PlatformColor) -> PlatformImage? {
        #if canImport(UIKit)
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        #else
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular).applying(.init(paletteColors: name.hasSuffix(".circle.fill") ? [.white, color] : [color])))
        #endif
    }

    #if canImport(UIKit)
    static func bezierPath(roundedRect r: CGRect, radius: CGFloat) -> UIBezierPath { UIBezierPath(roundedRect: r, cornerRadius: radius) }

    static func draw(_ size: CGSize, _ body: (CGRect) -> Void) -> UIImage {
        let size = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        return UIGraphicsImageRenderer(size: size).image { _ in body(CGRect(origin: .zero, size: size)) }
    }
    #else
    static func bezierPath(roundedRect r: CGRect, radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }

    /// Drawn when shown, so it follows light and dark mode.
    static func draw(_ size: CGSize, _ body: @escaping (CGRect) -> Void) -> NSImage {
        let size = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        return NSImage(size: size, flipped: true) { rect in
            body(rect)
            return true
        }
    }
    #endif
}

/// Per-editor drawing state the layout fragments read (they may draw off the main thread).
final class EditorDecorations: @unchecked Sendable {
    private let lock = NSLock()
    private var anchors: Set<String> = []

    var linkedAnchors: Set<String> {
        get { lock.withLock { anchors } }
        set { lock.withLock { anchors = newValue } }
    }
}
