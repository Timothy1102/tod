import CoreTransferable
import NotebookCore
import NotebookData
import NotebookEditor
import NotebookServices
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared by the system on current macOS and iOS.
    static let markdownText = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

extension NoteExport.Format {
    var title: LocalizedStringKey {
        switch self {
        case .markdown: "Markdown"
        case .pdf: "PDF"
        case .plainText: "Plain Text"
        }
    }

    var systemImage: String {
        switch self {
        case .markdown: "number"
        case .pdf: "doc.richtext"
        case .plainText: "doc.plaintext"
        }
    }

    var contentType: UTType {
        switch self {
        case .markdown: .markdownText
        case .pdf: .pdf
        case .plainText: .plainText
        }
    }
}

/// One note as a file to share or save (PLAN.md 3.5): made when the user picks a destination,
/// from the note as it is then (unsaved typing is saved first).
struct NoteExportItem: Transferable {
    let noteID: String
    let title: String
    let format: NoteExport.Format
    let store: IndexStore
    let editor: EditorController?

    var fileName: String { ExportFileName.safe(title) + "." + format.fileExtension }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .markdownText) { try await $0.file() }
            .exportingCondition { $0.format == .markdown }
            .suggestedFileName { $0.fileName }
        FileRepresentation(exportedContentType: .pdf) { try await $0.file() }
            .exportingCondition { $0.format == .pdf }
            .suggestedFileName { $0.fileName }
        FileRepresentation(exportedContentType: .plainText) { try await $0.file() }
            .exportingCondition { $0.format == .plainText }
            .suggestedFileName { $0.fileName }
    }

    @MainActor
    func data() throws -> Data {
        editor?.flush()
        guard let note = try store.record(Note.self, id: noteID) else { throw CocoaError(.fileNoSuchFile) }
        guard let text = store.readableText(of: note) else { throw NoteLockError.locked }
        switch format {
        case .markdown: return Data(NoteExport.markdown(title: note.title, markdown: text).utf8)
        case .plainText: return Data(NoteExport.plainText(title: note.title, markdown: text).utf8)
        case .pdf: return try NotePDF.data(title: note.title, markdown: text)
        }
    }

    func file() async throws -> SentTransferredFile {
        let data = try await MainActor.run { try self.data() }
        let dir = FileManager.default.temporaryDirectory.appending(path: "Export/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: fileName, directoryHint: .notDirectory)
        try data.write(to: url, options: .atomic)
        return SentTransferredFile(url)
    }
}

/// "Share As" (and on the Mac "Export As") for the note's More menu.
struct NoteExportMenu: View {
    let noteID: String
    let title: String
    let editor: EditorController
    @Binding var exporting: NoteExport.Format?
    @Environment(AppModel.self) private var model

    var body: some View {
        #if os(macOS)
        Menu("Export As", systemImage: "square.and.arrow.down") {
            ForEach(NoteExport.Format.allCases, id: \.self) { format in
                Button { exporting = format } label: { Label(format.title, systemImage: format.systemImage) }
            }
        }
        #endif
        Menu("Share As", systemImage: "square.and.arrow.up") {
            ForEach(NoteExport.Format.allCases, id: \.self) { format in
                let item = NoteExportItem(noteID: noteID, title: title, format: format, store: model.store, editor: editor)
                ShareLink(item: item, preview: SharePreview(item.fileName)) {
                    Label(format.title, systemImage: format.systemImage)
                }
            }
        }
    }
}

extension View {
    /// The save panel for "Export As" (Mac).
    func noteExporter(noteID: String, title: String, editor: EditorController, format: Binding<NoteExport.Format?>, model: AppModel) -> some View {
        let item = format.wrappedValue.map { NoteExportItem(noteID: noteID, title: title, format: $0, store: model.store, editor: editor) }
        return fileExporter(
            isPresented: Binding(get: { format.wrappedValue != nil }, set: { if !$0 { format.wrappedValue = nil } }),
            item: item,
            contentTypes: item.map { [$0.format.contentType] } ?? [],
            defaultFilename: item.map { ExportFileName.safe($0.title) }
        ) { result in
            if case .failure(let error) = result { model.report(error) }
            format.wrappedValue = nil
        }
    }
}
