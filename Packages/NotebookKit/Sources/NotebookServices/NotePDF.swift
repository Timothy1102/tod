import Foundation
import NotebookCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Makes a paginated PDF of a note from `NoteExport.html` (A4, or US Letter where that is the norm).
@MainActor
public enum NotePDF {
    public enum Error: Swift.Error { case renderingFailed }

    static var paperSize: CGSize {
        Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595.28, height: 841.89)
    }

    static let margin: CGFloat = 54

    public static func data(title: String, markdown: String) throws -> Data {
        try data(html: NoteExport.html(title: title, markdown: markdown), title: title)
    }

    #if canImport(UIKit)
    public static func data(html: String, title: String) throws -> Data {
        let paper = CGRect(origin: .zero, size: paperSize)
        let renderer = PageRenderer(paper: paper, printable: paper.insetBy(dx: margin, dy: margin))
        renderer.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, [kCGPDFContextTitle as String: title])
        let pages = max(renderer.numberOfPages, 1)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
        for page in 0..<pages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        guard data.length > 0 else { throw Error.renderingFailed }
        return data as Data
    }

    private final class PageRenderer: UIPrintPageRenderer {
        let paper: CGRect
        let printable: CGRect

        init(paper: CGRect, printable: CGRect) {
            self.paper = paper
            self.printable = printable
        }

        override var paperRect: CGRect { paper }
        override var printableRect: CGRect { printable }
    }

    #elseif canImport(AppKit)
    public static func data(html: String, title: String) throws -> Data {
        guard let text = NSAttributedString(html: Data(html.utf8), options: [.characterEncoding: String.Encoding.utf8.rawValue],
                                            documentAttributes: nil) else {
            throw Error.renderingFailed
        }
        let paper = paperSize
        let width = paper.width - 2 * margin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: paper.height - 2 * margin))
        view.textStorage?.setAttributedString(text)
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        view.sizeToFit()

        let info = NSPrintInfo()
        info.paperSize = paper
        info.topMargin = margin
        info.bottomMargin = margin
        info.leftMargin = margin
        info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false

        // A print operation saved to a file paginates; `pdfOperation(…to: data)` makes one tall page.
        let url = FileManager.default.temporaryDirectory.appending(path: "notebook-pdf-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.jobTitle = title
        guard op.run(), let data = try? Data(contentsOf: url), !data.isEmpty else { throw Error.renderingFailed }
        return data
    }
    #endif
}
