import Foundation
import NotebookCore
import NotebookData
import NotebookServices
import NotebookSync

/// A finished file operation, shown as an alert.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
    /// A folder to show in Finder (Mac) after an export.
    var reveal: URL?
}

/// The backup copy (PLAN.md 7.4): the folder the user picked, and how the last run went.
struct BackupState: Equatable {
    /// The folder picked (e.g. Google Drive's "My Drive"); the copy is a subfolder named like the sync folder.
    var folder: URL?
    var isRunning = false
    /// A backup was asked for while one was running: run again when it ends.
    var runAgain = false
    var lastRun: Date?
    var lastReport: FolderMirror.Report?
    var error: String?

    var isOn: Bool { folder != nil }
}

// MARK: - Backup mirror

extension AppModel {
    private static let lastBackupKey = "lastBackup.\(AppConfig.backupBookmarkKey)"

    /// Where the copy is written: `<backup folder>/<sync folder name>`.
    var backupDestination: URL? {
        guard let folder = backup.folder, let source = folderURL else { return nil }
        return FolderMirror.destination(in: folder, for: source)
    }

    var backupIsDue: Bool {
        guard backup.isOn else { return false }
        return backup.lastRun.map { Date.now.timeIntervalSince($0) > AppConfig.backupInterval } ?? true
    }

    func openBackupFolder() {
        backup.lastRun = UserDefaults.standard.object(forKey: Self.lastBackupKey) as? Date
        guard backupBookmark.hasFolder else {
            backupAccess = nil
            backup.folder = nil
            return
        }
        do {
            let access = try backupBookmark.open()
            backupAccess = access
            backup.folder = access.url
            backup.error = nil
        } catch {
            backupAccess = nil
            backup.folder = nil
            backup.error = String(localized: "The backup folder can’t be opened. Choose it again. (\(error.localizedDescription))")
        }
    }

    /// The user picked a folder (e.g. "My Drive") to keep the copy in. The first copy starts right away.
    func chooseBackupFolder(_ url: URL) {
        if let source = folderURL {
            let picked = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
            let sync = source.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
            if picked == sync || picked.hasPrefix(sync + "/") {
                backup.error = FolderMirror.Error.overlapping.localizedDescription
                return
            }
        }
        do {
            try backupBookmark.save(url)
        } catch {
            backup.error = error.localizedDescription
            return
        }
        backup.lastReport = nil
        backup.lastRun = nil
        UserDefaults.standard.removeObject(forKey: Self.lastBackupKey)
        openBackupFolder()
        Task { await backUpNow() }
    }

    /// Stops updating the copy. The copy itself stays where it is.
    func stopBackup() {
        backupTask?.cancel()
        backupBookmark.clear()
        backupAccess = nil
        backup = BackupState()
        UserDefaults.standard.removeObject(forKey: Self.lastBackupKey)
    }

    func scheduleBackup(after delay: Duration = AppConfig.backupDelay) {
        guard backup.isOn else { return }
        backupTask?.cancel()
        backupTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.backUpNow()
        }
    }

    /// Brings the copy up to date now.
    /// - Parameter allowMassDeletion: the user confirmed removing many files from the copy at once.
    func backUpNow(allowMassDeletion: Bool = false) async {
        guard let source = folderURL, let destination = backupDestination else { return }
        guard !backup.isRunning else {
            backup.runAgain = true
            return
        }
        backup.isRunning = true
        let mirror = FolderMirror(source: source, destination: destination)
        let result = await Task.detached(priority: .utility) {
            Result { try mirror.run(allowMassDeletion: allowMassDeletion) }
        }.value
        backup.isRunning = false
        switch result {
        case .success(let report):
            backup.lastReport = report
            backup.error = report.failures.isEmpty
                ? nil
                : String(localized: "\(report.failures.count) files could not be copied. They are retried on the next backup.")
            backup.lastRun = .now
            UserDefaults.standard.set(backup.lastRun, forKey: Self.lastBackupKey)
        case .failure(let error):
            backup.error = error.localizedDescription
        }
        if backup.runAgain {
            backup.runAgain = false
            scheduleBackup(after: .seconds(2))
        }
    }
}

// MARK: - Tidy export and Markdown import

extension AppModel {
    /// Asks where to put a tidy copy of everything (Mac: a folder panel; iPhone: the folder picker).
    func requestTidyExport() {
        #if os(macOS)
        if let url = MacPanels.chooseFolder(
            title: String(localized: "Export from Tod"),
            message: String(localized: "Tod makes a new folder here with every note, project and todo as Markdown files named after their titles."),
            prompt: String(localized: "Export Here")
        ) {
            Task { await exportTidyCopy(to: url) }
        }
        #else
        filePickerPurpose = .exportDestination
        filePicker = .exportDestination
        #endif
    }

    /// Asks for Markdown files or a folder of them to import.
    func requestImport() {
        #if os(macOS)
        let urls = MacPanels.chooseImportSources()
        if !urls.isEmpty { Task { await importMarkdown(from: urls) } }
        #else
        filePickerPurpose = .importSource
        filePicker = .importSource
        #endif
    }

    /// Writes `Tod Export <date>` into `parent` (PLAN.md 3.5 "tidy export").
    func exportTidyCopy(to parent: URL) async {
        let accessing = parent.startAccessingSecurityScopedResource()
        defer { if accessing { parent.stopAccessingSecurityScopedResource() } }
        let files: [ExportedFile]
        do {
            files = try store.tidyExportFiles()
        } catch {
            report(error)
            return
        }
        let name = String(localized: "Tod Export \(LocalDate.today().description)")
        let attachments = folderURL
        busyMessage = String(localized: "Exporting…")
        defer { busyMessage = nil }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try ExportWriter.write(files, named: name, in: parent, attachmentsFrom: attachments) }
        }.value
        switch result {
        case .success(let url):
            let notes = files.count { $0.path.hasPrefix(TidyExport.notesDirectory + "/") || $0.path.hasPrefix(TidyExport.archiveDirectory + "/") }
            let projects = files.count { $0.path.hasPrefix(TidyExport.projectsDirectory + "/") }
            var message = String(localized: "\(Self.counted(notes, "note", "notes")) and \(Self.counted(projects, "project", "projects")), with their todos, are in “\(url.lastPathComponent)”.")
            if let locked = try? store.lockedNoteCount(), locked > 0 {
                message += " " + String(localized: "\(Self.counted(locked, "locked note was", "locked notes were")) left out.")
            }
            notice = Notice(title: String(localized: "Export finished"), message: message, reveal: url)
        case .failure(let error):
            report(error)
        }
    }

    /// Imports Markdown files, or folders of them, as new notes (PLAN.md 3.5, 8.1).
    /// Each folder becomes a new top-level folder; loose files go to All Notes.
    func importMarkdown(from urls: [URL]) async {
        guard hasFolder else { return }
        let syncFolder = folderURL
        busyMessage = String(localized: "Importing…")
        defer { busyMessage = nil }
        var notes = 0
        var folders: [String] = []
        var skipped = 0
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let read = await Task.detached(priority: .userInitiated) {
                Result { try MarkdownFileReader.read(url, syncFolder: syncFolder) }
            }.value
            do {
                let (rootName, sources) = try read.get()
                let plan = try store.importPlan(sources, rootName: rootName)
                try store.apply(plan)
                notes += plan.notes.count
                skipped += plan.skipped.count
                if let root = plan.folders.first, plan.rootFolder != nil { folders.append(root.name) }
            } catch {
                report(error)
                return
            }
        }
        var message: String
        if notes == 0 {
            message = String(localized: "No Markdown or text files were found.")
        } else if folders.isEmpty {
            message = String(localized: "\(Self.counted(notes, "note", "notes")) added to All Notes.")
        } else {
            let list = folders.map { "“\($0)”" }.formatted(.list(type: .and))
            message = String(localized: "\(Self.counted(notes, "note", "notes")) added, in the folder \(list).")
        }
        if skipped > 0 {
            message += " " + String(localized: "\(Self.counted(skipped, "file was", "files were")) left out (larger than 5 MB).")
        }
        notice = Notice(title: String(localized: "Import finished"), message: message)
    }

    /// Result of the iPhone file picker for export or import.
    func handleFilePicker(_ purpose: FilePickerPurpose, _ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls) where !urls.isEmpty:
            switch purpose {
            case .exportDestination: Task { await exportTidyCopy(to: urls[0]) }
            case .importSource: Task { await importMarkdown(from: urls) }
            }
        case .success:
            break
        case .failure(let error):
            report(error)
        }
    }
}

extension AppModel {
    /// "1 note", "3 notes".
    static func counted(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }
}

/// What the shared file picker (iPhone) is open for.
enum FilePickerPurpose: Identifiable, Hashable {
    case exportDestination, importSource
    var id: Self { self }
}
