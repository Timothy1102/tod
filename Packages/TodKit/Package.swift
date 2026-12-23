// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TodKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "TodCore", targets: ["TodCore"]),
        .library(name: "TodSync", targets: ["TodSync"]),
        .library(name: "TodData", targets: ["TodData"]),
        .library(name: "TodEditor", targets: ["TodEditor"]),
        .library(name: "TodServices", targets: ["TodServices"]),
        .library(name: "TodShared", targets: ["TodShared"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
    ],
    targets: [
        // Pure Swift: values, file formats, record types, merge logic. No UI, no I/O.
        .target(name: "TodCore", dependencies: [.product(name: "Yams", package: "Yams")]),
        // Folder access and the sync engine. Foundation only.
        .target(name: "TodSync", dependencies: ["TodCore"]),
        // SwiftData index (a rebuildable cache of the folder) + outbox.
        .target(name: "TodData", dependencies: ["TodCore", "TodSync", "TodShared"]),
        // The TextKit 2 rich text editor (UIKit on iOS, AppKit on the Mac).
        .target(name: "TodEditor", dependencies: ["TodCore"]),
        // System services: reminder notifications, Apple Reminders mirror, Spotlight, backup mirror,
        // export/import files, PDF (later AI).
        .target(name: "TodServices", dependencies: ["TodCore"]),
        // What the app shares with its extensions (widgets, share sheet): deep links, the widget
        // snapshot, the inbox of queued actions. Foundation only, so extensions stay small.
        .target(name: "TodShared"),

        .testTarget(name: "TodCoreTests", dependencies: ["TodCore"]),
        .testTarget(name: "TodSyncTests", dependencies: ["TodSync", "TodCore"]),
        .testTarget(name: "TodEditorTests", dependencies: ["TodEditor", "TodCore"]),
        .testTarget(name: "TodDataTests", dependencies: ["TodData", "TodSync", "TodCore", "TodShared"]),
        .testTarget(name: "TodServicesTests", dependencies: ["TodServices", "TodCore"]),
        .testTarget(name: "TodSharedTests", dependencies: ["TodShared"]),
    ]
)
