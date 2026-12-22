import NotebookShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The share sheet entry: text and links from any app become an Inbox todo or a note (PLAN.md 3.3).
///
/// The extension cannot reach the sync folder, so it leaves the item in the App Group's inbox and the
/// app files it the next time it runs (at once if it is running).
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel()
        let host = UIHostingController(rootView: ShareView(model: model, finish: { [weak self] saved in self?.finish(saved: saved) }))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.load(items) }
    }

    private func finish(saved: Bool) {
        if saved {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        }
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Kind: Hashable { case todo, note }

    var kind: Kind = .todo
    var title = ""
    var notes = ""
    var loading = true
    var error: String?

    /// Reads what was shared: a page title or text, and a link.
    func load(_ items: [NSExtensionItem]) async {
        var texts: [String] = []
        var urls: [URL] = []
        var subject: String?
        for item in items {
            if let t = item.attributedTitle?.string, !t.isEmpty { subject = subject ?? t }
            if let t = item.attributedContentText?.string, !t.isEmpty { texts.append(t) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await provider.load(URL.self) {
                    if url.isFileURL { continue }
                    urls.append(url)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = await provider.loadText() {
                    texts.append(text)
                }
            }
        }
        // Text that is only the link adds nothing.
        texts = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { t in !t.isEmpty && !urls.contains { $0.absoluteString == t } }
        let unique = texts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

        // Title: the page title or the first line of the text; the rest goes into the notes.
        var body = unique
        if let subject {
            title = subject
        } else if let first = body.first, !first.contains("\n"), first.count <= 140 {
            title = first
            body.removeFirst()
        } else if let url = urls.first {
            title = url.host(percentEncoded: false) ?? url.absoluteString
        }
        notes = (body + urls.map(\.absoluteString)).joined(separator: "\n\n")
        if title.isEmpty, notes.contains("\n") == false, notes.count <= 140 {
            title = notes
            notes = ""
        }
        loading = false
    }

    func save() -> Bool {
        guard let inbox = SharedInbox.appGroup() else {
            error = String(localized: "Tod can’t receive shared items on this device (its App Group is not available).")
            return false
        }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch kind {
            case .todo: try inbox.add(.addTodo(title: title, notes: notes, parse: false))
            case .note: try inbox.add(.createNote(title: title, body: notes))
            }
        } catch {
            self.error = error.localizedDescription
            return false
        }
        DarwinNotification.post(SharedInbox.didChangeNotification)
        return true
    }
}

struct ShareView: View {
    @Bindable var model: ShareModel
    let finish: (Bool) -> Void
    @FocusState private var titleFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Picker("Add as", selection: $model.kind) {
                    Text("Todo in Inbox").tag(ShareModel.Kind.todo)
                    Text("Note").tag(ShareModel.Kind.note)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    TextField(model.kind == .todo ? "Todo" : "Title", text: $model.title, axis: .vertical)
                        .focused($titleFocused)
                        .font(.headline)
                    TextField(model.kind == .todo ? "Notes" : "Text", text: $model.notes, axis: .vertical)
                        .lineLimit(3...12)
                }
                Section {
                } footer: {
                    if let error = model.error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("It appears in Tod the next time you open it.")
                    }
                }
            }
            .overlay { if model.loading { ProgressView() } }
            .navigationTitle("Tod")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { finish(false) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { if model.save() { finish(true) } }
                        .disabled(model.loading || (model.title.trimmingCharacters(in: .whitespaces).isEmpty && model.notes.isEmpty))
                }
            }
        }
        .onChange(of: model.loading) { if !model.loading { titleFocused = true } }
    }
}

private extension NSItemProvider {
    /// The shared item as a link or text, or nil if it can't be read as one.
    @MainActor
    func load<T: _ObjectiveCBridgeable & Sendable>(_ type: T.Type) async -> T? where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in
            _ = loadObject(ofClass: type) { item, _ in done.resume(returning: item) }
        }
    }

    /// Plain text. Apps that attach it with `NSItemProvider(item:typeIdentifier:)` send an archived string,
    /// which `loadObject` can't read.
    @MainActor
    func loadText() async -> String? {
        if let text = await load(String.self) { return text }
        guard let type = registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .plainText) == true }) else { return nil }
        let data: Data? = await withCheckedContinuation { done in
            _ = loadDataRepresentation(forTypeIdentifier: type) { data, _ in done.resume(returning: data) }
        }
        guard let data else { return nil }
        let item = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self, NSAttributedString.self], from: data)
        return (item as? String) ?? (item as? NSAttributedString)?.string ?? String(data: data, encoding: .utf8)
    }
}
