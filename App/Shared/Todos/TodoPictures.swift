import TodCore
import TodData
import TodEditor
import TodServices
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

// Pictures in the notes and comments of todos (`PicturedText`). The text fields hold plain text, so the pictures are
// shown under them, and added with a button, ⌘V or drag and drop.

extension AppModel {
    /// Puts pictures into `attachments/`. The caller then adds them to the todo.
    func storePictures(_ inputs: [AttachmentInput], forTodo id: String) async -> [PicturedText.Picture] {
        var subdirectory: String?
        perform { subdirectory = try store.attachmentDirectory(ofTodo: id) }
        guard let subdirectory else { return [] }
        var pictures: [PicturedText.Picture] = []
        for input in inputs where input.isImage {
            guard case .image(let source, let alt)? = await storeAttachment(input, in: subdirectory) else { continue }
            pictures.append(.init(source: source, alt: alt))
        }
        // Until they are in a saved comment, nothing else knows of them.
        checkLater(pictures.map(\.source))
        return pictures
    }

    func addPictures(_ inputs: [AttachmentInput], toNotesOf id: String) {
        Task {
            let pictures = await storePictures(inputs, forTodo: id)
            guard !pictures.isEmpty else { return }
            update(Todo.self, id: id) { $0.notes.pictures += pictures }
        }
    }

    func removePicture(_ source: String, fromNotesOf id: String) {
        guard let todo = try? store.record(Todo.self, id: id), let index = todo.notes.sources.firstIndex(of: source) else { return }
        let picture = todo.notes.pictures[index]
        update(Todo.self, id: id) { $0.notes.pictures.removeAll { $0 == picture } }
        checkLater([source])
        show(Toast(symbol: "photo", text: String(localized: "Image removed")) { [weak self] _ in
            self?.update(Todo.self, id: id) {
                guard !$0.notes.pictures.contains(picture) else { return }
                $0.notes.pictures.insert(picture, at: min(index, $0.notes.pictures.count))
            }
        })
    }

    func removeComment(_ comment: TodoComment, ofTodo id: String) {
        update(Todo.self, id: id) { $0.removeComment(comment.id) }
        // There is no Undo for this.
        checkSoon(comment.content.sources)
    }
}

/// Pictures as thumbnails, in rows. A click opens one in Quick Look.
struct PictureThumbnails: View {
    let sources: [String]
    /// Shows a ✕ on each.
    var remove: ((String) -> Void)?
    @Environment(AppModel.self) private var model
    @State private var previewURL: URL?

    var body: some View {
        if !sources.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(Array(sources.enumerated()), id: \.offset) { i, source in
                    thumbnail(source, label: Text("Image \(i + 1) of \(sources.count)")).id(source)
                }
            }
            .quickLookPreview($previewURL)
        }
    }

    private func thumbnail(_ source: String, label: Text) -> some View {
        Button {
            previewURL = model.attachmentResolver(source)
        } label: {
            AttachmentThumbnail(source: source, maxSize: CGSize(width: 220, height: 150), resolve: model.attachmentResolver)
                .contentShape(.rect)
        }
        // Not borderless, which would tint the picture. Each button in a row of a form then still works on its own.
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .overlay(alignment: .topTrailing) {
            if let remove {
                Button { remove(source) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.title3)
                        .padding(4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Remove this image")
                .accessibilityLabel(Text("Remove image"))
            }
        }
        .contextMenu {
            Button("Open Image", systemImage: "eye") { previewURL = model.attachmentResolver(source) }
            if let remove {
                Button("Remove Image", systemImage: "trash", role: .destructive) { remove(source) }
            }
        }
    }
}

/// Asks for pictures: an open panel on the Mac; the photo library, camera, Files or the clipboard on iPhone.
struct AddPictureButton: View {
    let add: ([AttachmentInput]) -> Void

    #if os(macOS)
    var body: some View {
        Button("Add Image", systemImage: "photo.badge.plus") {
            let urls = MacPanels.chooseImages()
            if !urls.isEmpty { add(urls.map(AttachmentInput.file)) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("Add an image. You can also paste one into the text or drop it here.")
    }
    #else
    @Environment(AppModel.self) private var model
    @State private var choosingPhotos = false
    @State private var choosingFiles = false
    @State private var takingPhoto = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        Menu("Add Image", systemImage: "photo.badge.plus") {
            Button("Photo Library", systemImage: "photo.on.rectangle") { choosingPhotos = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo", systemImage: "camera") { takingPhoto = true }
            }
            Button("Choose File", systemImage: "folder") { choosingFiles = true }
            Button("Paste Image", systemImage: "doc.on.clipboard", action: paste)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: 10, matching: .images, preferredItemEncoding: .current)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await load(items) }
        }
        .background {
            // Presentations of the same kind on one view would hide each other.
            Color.clear.fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): add(urls.map(AttachmentInput.file))
                case .failure(let error): model.report(error)
                }
            }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { data in add([.data(data, fileExtension: "jpg", name: nil)]) }.ignoresSafeArea()
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        var inputs: [AttachmentInput] = []
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
                inputs.append(.data(data, fileExtension: type?.preferredFilenameExtension ?? "jpg", name: nil))
            } catch {
                model.report(error)
            }
        }
        add(inputs)
    }

    private func paste() {
        let images = AttachmentInput.images(from: .general)
        if images.isEmpty { model.errorMessage = String(localized: "There is no image on the clipboard.") } else { add(images) }
    }
    #endif
}

extension View {
    /// Takes pictures dropped here and, on the Mac, pasted with ⌘V while `isWriting`: a text field knows nothing of them.
    func takesPictures(isWriting: Bool, add: @escaping ([AttachmentInput]) -> Void) -> some View {
        modifier(TakesPictures(isWriting: isWriting, add: add))
    }
}

private struct TakesPictures: ViewModifier {
    let isWriting: Bool
    let add: ([AttachmentInput]) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
                Task { @MainActor in
                    var inputs: [AttachmentInput] = []
                    for provider in providers {
                        if let input = await Self.load(provider), input.isImage { inputs.append(input) }
                    }
                    if !inputs.isEmpty { add(inputs) }
                }
                return true
            }
            .overlay {
                if isTargeted { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2).padding(-4) }
            }
            #if os(macOS)
            .background(PastesPictures(isWriting: isWriting, add: add))
            #endif
    }

    private static func load(_ provider: NSItemProvider) async -> AttachmentInput? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
            }
            if let url, url.isFileURL { return .file(url) }
        }
        return provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) ? await .image(from: provider) : nil
    }
}

#if os(macOS)
/// Reads ⌘V before the text field, which can't paste a picture and would beep. With text on the clipboard, or while
/// another field has the keyboard, it does nothing.
private struct PastesPictures: NSViewRepresentable {
    let isWriting: Bool
    let add: ([AttachmentInput]) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {
        view.isWriting = isWriting
        view.add = add
    }

    final class Watcher: NSView {
        var isWriting = false
        var add: ([AttachmentInput]) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard isWriting, let window, event.window === window,
                  event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let inputs = AttachmentInput.read(from: .general)?.filter(\.isImage), !inputs.isEmpty else { return false }
            add(inputs)
            return true
        }
    }
}
#else
private struct CameraPicker: UIViewControllerRepresentable {
    let add: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(add: add) { dismiss() } }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let add: (Data) -> Void
        let close: () -> Void

        init(add: @escaping (Data) -> Void, close: @escaping () -> Void) {
            self.add = add
            self.close = close
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.85) { add(data) }
            close()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { close() }
    }
}
#endif
