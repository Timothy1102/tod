import AppKit
import NotebookCore
import UniformTypeIdentifiers

/// Open panels for picking export, import and backup locations on the Mac (with a prompt and a
/// sentence explaining what happens, which SwiftUI's file importer can't show).
@MainActor
enum MacPanels {
    static func chooseFolder(title: String, message: String, prompt: String, directory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = prompt
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let directory { panel.directoryURL = directory }
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseImages() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Add Image")
        panel.message = String(localized: "Choose images to add to the todo.")
        panel.prompt = String(localized: "Add")
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        NSApp.activate()
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseImportSources() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import Markdown Files")
        panel.message = String(localized: "Choose Markdown or text files, or a folder of them (an Obsidian vault, for example). A folder comes in as a new folder in Tod, with its subfolders.")
        panel.prompt = String(localized: "Import")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder, .plainText] + MarkdownImport.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        NSApp.activate()
        return panel.runModal() == .OK ? panel.urls : []
    }
}
