import Foundation
import NotebookData

/// Folder and tag counts, read in the background after changes (see `LibraryStats`).
extension AppModel {
    private static var statsKey: String { "libraryStats.\(AppConfig.indexName)" }

    /// The counts of the last run, so the sidebar is complete as soon as the window opens.
    static func savedStats() -> LibraryStats {
        UserDefaults.standard.data(forKey: statsKey).flatMap { try? JSONDecoder().decode(LibraryStats.self, from: $0) } ?? LibraryStats()
    }

    /// Changes in quick succession are counted once.
    func refreshStats(after delay: Duration = .milliseconds(150)) {
        statsTask?.cancel()
        statsTask = Task { [weak self, container = store.container] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let read = await Task.detached(priority: .userInitiated) { try? LibraryStats.read(from: container) }.value
            guard let self, !Task.isCancelled, let read, read != stats else { return }
            stats = read
            if let data = try? JSONEncoder().encode(read) { UserDefaults.standard.set(data, forKey: Self.statsKey) }
        }
    }
}
