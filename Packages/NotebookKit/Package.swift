// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotebookKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "NotebookCore", targets: ["NotebookCore"]),
        .library(name: "NotebookSync", targets: ["NotebookSync"]),
        .library(name: "NotebookData", targets: ["NotebookData"]),
        .library(name: "NotebookEditor", targets: ["NotebookEditor"]),
        .library(name: "NotebookServices", targets: ["NotebookServices"]),
        .library(name: "NotebookShared", targets: ["NotebookShared"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
    ],
    targets: [
        // Pure Swift: values, file formats, record types, merge logic. No UI, no I/O.
        .target(name: "NotebookCore", dependencies: [.product(name: "Yams", package: "Yams")]),
        // Folder access and the sync engine. Foundation only.
        .target(name: "NotebookSync", dependencies: ["NotebookCore"]),
        // SwiftData index (a rebuildable cache of the folder) + outbox.
        .target(name: "NotebookData", dependencies: ["NotebookCore", "NotebookSync", "NotebookShared"]),
        // The TextKit 2 rich text editor (UIKit on iOS, AppKit on the Mac).
        .target(name: "NotebookEditor", dependencies: ["NotebookCore"]),
        // System services: reminder notifications, Apple Reminders mirror, Spotlight, backup mirror,
        // export/import files, PDF (later AI).
        .target(name: "NotebookServices", dependencies: ["NotebookCore"]),
        // What the app shares with its extensions (widgets, share sheet): deep links, the widget
        // snapshot, the inbox of queued actions. Foundation only, so extensions stay small.
        .target(name: "NotebookShared"),

        .testTarget(name: "NotebookCoreTests", dependencies: ["NotebookCore"]),
        .testTarget(name: "NotebookSyncTests", dependencies: ["NotebookSync", "NotebookCore"]),
        .testTarget(name: "NotebookEditorTests", dependencies: ["NotebookEditor", "NotebookCore"]),
        .testTarget(name: "NotebookDataTests", dependencies: ["NotebookData", "NotebookSync", "NotebookCore", "NotebookShared"]),
        .testTarget(name: "NotebookServicesTests", dependencies: ["NotebookServices", "NotebookCore"]),
        .testTarget(name: "NotebookSharedTests", dependencies: ["NotebookShared"]),
    ]
)
