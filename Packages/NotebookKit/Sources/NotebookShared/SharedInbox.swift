import Foundation

/// Something an extension (share sheet, widget button) asks the app to do. Extensions cannot reach
/// the sync folder or the index, so they leave these in the App Group and the app applies them the
/// next time it runs (at once if it is running: see `SharedInbox.didChangeNotification`).
public enum SharedAction: Codable, Hashable, Sendable {
    /// A new todo in the Inbox. `parse`: read dates, `#tags`, `!priority` from the title as quick add does.
    case addTodo(title: String, notes: String, parse: Bool)
    case createNote(title: String, body: String)
    case completeTodo(id: String)
}

public struct QueuedAction: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var action: SharedAction

    public init(id: UUID = UUID(), date: Date = .now, action: SharedAction) {
        self.id = id
        self.date = date
        self.action = action
    }
}

/// A folder of queued actions, one small JSON file each.
///
/// One file per action means writers never touch the same file, so the extension and the app need no
/// locking: an action is written atomically and removed only after the app has applied it.
public struct SharedInbox: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The inbox in this build's App Group, if it has one.
    public static func appGroup() -> SharedInbox? {
        SharedContainer.url().map { SharedInbox(directory: $0.appending(path: "Inbox", directoryHint: .isDirectory)) }
    }

    /// Posted (cross-process, Darwin notify) after an extension adds an action.
    public static var didChangeNotification: String { "\(BuildInfo.appGroup ?? "notebook").inbox" }

    public func add(_ action: SharedAction, now: Date = .now) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = QueuedAction(date: now, action: action)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(item).write(to: fileURL(item.id), options: .atomic)
    }

    /// Queued actions, oldest first. Unreadable files are skipped (and left for a later version).
    public func pending() -> [QueuedAction] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? decoder.decode(QueuedAction.self, from: $0) } }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }

    /// Todos completed from a widget whose completion the app has not applied yet.
    public func pendingCompletions() -> Set<String> {
        Set(pending().compactMap { if case .completeTodo(let id) = $0.action { id } else { nil } })
    }

    public func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    private func fileURL(_ id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).json")
    }
}

/// The App Group container: the widget snapshot and the inbox live here.
public enum SharedContainer {
    public static func url() -> URL? {
        guard let group = BuildInfo.appGroup else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
}

/// Cross-process "something changed" pings (Darwin notifications carry no data).
public enum DarwinNotification {
    public static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Calls `handler` on the main queue whenever `name` is posted, for the life of the process.
    public static func observe(_ name: String, _ handler: @escaping @MainActor @Sendable () -> Void) {
        Observers.shared.add(name, handler)
    }

    private final class Observers: @unchecked Sendable {
        static let shared = Observers()
        private let lock = NSLock()
        private var handlers: [String: [@MainActor @Sendable () -> Void]] = [:]

        func add(_ name: String, _ handler: @escaping @MainActor @Sendable () -> Void) {
            lock.lock()
            let first = handlers[name] == nil
            handlers[name, default: []].append(handler)
            lock.unlock()
            guard first else { return }
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(), nil,
                { _, _, name, _, _ in
                    guard let name = name?.rawValue as String? else { return }
                    Observers.shared.fire(name)
                },
                name as CFString, nil, .deliverImmediately
            )
        }

        func fire(_ name: String) {
            lock.lock()
            let list = handlers[name] ?? []
            lock.unlock()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { for h in list { h() } }
            }
        }
    }
}
