import NotebookCore
import SwiftUI

/// A small version of a picture in `attachments/`, for views other than the note editor. It is loaded in the
/// background; one that is still in iCloud is downloaded and appears when it is here.
public struct AttachmentThumbnail: View {
    let source: String
    let maxSize: CGSize
    let resolve: @Sendable (String) -> URL?
    /// Nil until the view is on screen, so that lists don't load what nobody sees.
    @State private var images: AttachmentImages?
    @State private var changes = 0

    /// - Parameters:
    ///   - source: the link to the picture (`../attachments/x.png`).
    ///   - maxSize: the picture keeps its shape and is never enlarged.
    ///   - resolve: where the file is.
    public init(source: String, maxSize: CGSize, resolve: @escaping @Sendable (String) -> URL?) {
        self.source = source
        self.maxSize = maxSize
        self.resolve = resolve
    }

    public var body: some View {
        let _ = changes
        Group {
            if let image = images?.image(for: source) {
                let size = fitted(image.size)
                picture(image).resizable().interpolation(.high).frame(width: size.width, height: size.height)
            } else {
                Text(images?.state(for: source).message(alt: "") ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(8)
                    .frame(width: min(120, maxSize.width), height: min(90, maxSize.height))
                    .background(.quaternary.opacity(0.5))
            }
        }
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)) }
        .task(id: source) {
            let images = AttachmentImages(maxPixels: Int(max(maxSize.width, maxSize.height) * 3))
            images.setResolver(resolve)
            images.onChange = { _ in changes += 1 }
            self.images = images
        }
    }

    private func fitted(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return maxSize }
        let scale = min(maxSize.width / size.width, maxSize.height / size.height, 1)
        // A long, thin picture still has to be large enough to click.
        return CGSize(width: max(size.width * scale, 24), height: max(size.height * scale, 24))
    }

    private func picture(_ image: PlatformImage) -> Image {
        #if canImport(UIKit)
        Image(uiImage: image)
        #else
        Image(nsImage: image)
        #endif
    }
}
