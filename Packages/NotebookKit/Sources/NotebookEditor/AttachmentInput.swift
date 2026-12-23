import Foundation
import NotebookCore
import UniformTypeIdentifiers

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

    public var isImage: Bool {
        switch self {
        case .data(_, let ext, _): AttachmentPath.isImage(fileName: "x." + ext)
        case .file(let url): AttachmentPath.isImage(fileName: url.lastPathComponent)
        }
    }

    /// A picked, dropped or shared image, in its own format (HEIC, JPEG, PNG, …).
    @MainActor public static func image(from provider: NSItemProvider) async -> AttachmentInput? {
        let type = provider.registeredContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
        let ext = type.preferredFilenameExtension ?? "jpg"
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in
                continuation.resume(returning: data.map { AttachmentInput.data($0, fileExtension: ext, name: nil) })
            }
        }
    }

    #if os(macOS)
    /// Files (from Finder) or a picture (copied from another app) on a pasteboard.
    public static func read(from pb: NSPasteboard) -> [AttachmentInput]? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { AttachmentInput.file($0) }
        }
        if pb.string(forType: .string) == nil {
            if let png = pb.data(forType: .png) { return [.data(png, fileExtension: "png", name: nil)] }
            if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                return [.data(png, fileExtension: "png", name: nil)]
            }
        }
        return nil
    }
    #else
    /// The pictures on the pasteboard, in their own format.
    @MainActor public static func images(from pb: UIPasteboard) -> [AttachmentInput] {
        let types: [(UTType, String)] = [(.heic, "heic"), (.jpeg, "jpg"), (.png, "png"), (.gif, "gif")]
        return pb.items.compactMap { item in
            for (type, ext) in types {
                if let data = item[type.identifier] as? Data { return .data(data, fileExtension: ext, name: nil) }
            }
            if let image = item[UTType.image.identifier] as? UIImage ?? item.values.compactMap({ $0 as? UIImage }).first,
               let data = image.jpegData(compressionQuality: 0.9) {
                return .data(data, fileExtension: "jpg", name: nil)
            }
            return nil
        }
    }
    #endif
}
