import NotebookCore
import NotebookData
import NotebookSync
import SwiftData
import SwiftUI

/// The small mark on a row whose note or todo was merged after being edited on two devices at once.
struct ConflictBadge: View {
    var body: some View {
        Image(systemName: "arrow.triangle.merge")
            .font(.caption)
            .foregroundStyle(.orange)
            .help("Edited on two devices at once. The other version is in Version History.")
            .accessibilityLabel(Text("Conflict resolved"))
    }
}

/// Shown above a note or todo that was merged after a conflict, until the user looks at it.
struct ConflictBanner: View {
    let path: RecordPath
    let showHistory: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hasUnseenConflict(path) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "arrow.triangle.merge").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Changed on two devices at once").font(.callout.weight(.semibold))
                    Text("Changes to different fields were combined. Where both devices changed the same thing, the newer edit is shown and the other one is kept in Version History.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .overlay(alignment: .bottomTrailing) {
                HStack {
                    Button("OK") { model.markConflictsSeen(path) }
                    Button("Show Versions", action: showHistory).buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
                .alignmentGuide(.bottom) { $0[.top] - 6 }
            }
            .padding(.bottom, 30)
            .padding(12)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

/// The local version history of one note or todo: conflict losers, earlier versions, and what a restore replaced.
/// Pick a version to read it, then restore it if you want it back.
struct VersionHistoryView: View {
    let path: RecordPath
    /// Called after a version was restored (an open editor reloads from the store).
    var onRestore: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [VersionInfo] = []
    @State private var current: RecordFile?
    @State private var loaded = false
    @State private var isLocked = false

    var body: some View {
        NavigationStack {
            CardList {
                if let current {
                    Section {
                        VersionRow(title: String(localized: "Current version"), date: current.updated ?? .now, reason: nil,
                                   summary: summary(current), sameAsCurrent: false)
                    }
                }
                Section {
                    ForEach(versions) { v in
                        NavigationLink(value: v.id) {
                            VersionRow(title: nil, date: v.edited, reason: v.reason, summary: summary(v.content),
                                       sameAsCurrent: current.map { sameContent($0, v.content) } ?? false)
                        }
                    }
                } footer: {
                    ListFooter("Versions are kept on this device only. Notes keep an earlier version at most every 10 minutes while you edit; the side that lost a conflict is always kept.")
                }
            }
            .overlay {
                if loaded && versions.isEmpty {
                    ContentUnavailableView("No earlier versions", systemImage: "clock.arrow.circlepath",
                                           description: Text("Earlier versions appear here as you edit, and when an edit from another device conflicts with yours."))
                }
            }
            .navigationDestination(for: VersionInfo.ID.self) { id in
                if let v = versions.first(where: { $0.id == id }) {
                    VersionDetail(version: v, current: current) {
                        model.restoreVersion(v)
                        onRestore?()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Version History")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 460, idealHeight: 560)
        #endif
        .modifier(CoversWhenLeaving(isOn: isLocked))
        .task {
            load()
            // Looking at the history acknowledges the conflict.
            model.markConflictsSeen(path)
        }
    }

    private func load() {
        versions = (try? model.store.readableHistory(of: path)) ?? []
        current = (try? model.store.record(path)).map { model.store.readable($0.content) }
        isLocked = path.kind == .note && (try? model.store.isLocked(note: path.id)) == true
        loaded = true
    }

    private func summary(_ file: RecordFile) -> String {
        let title = (file["title"]?.scalarText ?? "").orUntitled()
        let text: String
        switch path.kind {
        case .note where LockedText.isLocked(file.body): text = String(localized: "Locked")
        case .note: text = PlainText.preview(markdown: file.body, title: title, maxLength: 120)
        default: text = file.body.split(separator: "\n").first.map(String.init) ?? ""
        }
        return text.isEmpty ? title : "\(title) — \(text)"
    }

    /// Same title and text (notes) or the same fields (others), ignoring `updated`.
    private func sameContent(_ a: RecordFile, _ b: RecordFile) -> Bool {
        if path.kind == .note { return a["title"] == b["title"] && a.body == b.body }
        return a.frontMatter.removing(["updated"]) == b.frontMatter.removing(["updated"]) && a.body == b.body
    }
}

private struct VersionRow: View {
    let title: String?
    let date: Date
    let reason: VersionReason?
    let summary: String
    let sameAsCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title ?? date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                if let reason { ReasonTag(reason: reason) }
                if sameAsCurrent {
                    Text("Same as now").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

private struct ReasonTag: View {
    let reason: VersionReason
    @Environment(AppModel.self) private var model

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var label: String {
        switch reason {
        case .conflict: String(localized: "Conflicting edit")
        case .snapshot: String(localized: "Earlier version")
        case .restore: String(localized: "Before a restore")
        }
    }

    private var color: Color {
        switch reason {
        case .conflict: .orange
        case .snapshot: .secondary
        case .restore: model.appearance.accentColor
        }
    }
}

/// One version, readable, with Restore.
private struct VersionDetail: View {
    let version: VersionInfo
    let current: RecordFile?
    let restore: () -> Void
    @State private var confirming = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ReasonTag(reason: version.reason)
                    Text("Edited \(version.edited.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                content
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(version.edited.formatted(date: .abbreviated, time: .shortened))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Restore This Version", systemImage: "clock.arrow.circlepath") { confirming = true }
            }
        }
        .confirmationDialog("Restore this version?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Restore", action: restore)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(restoreMessage)
        }
    }

    private var restoreMessage: String {
        switch version.path.kind {
        case .note: String(localized: "The title and text go back to this version. What the note holds now is kept in Version History.")
        default: String(localized: "Every field goes back to this version. What it holds now is kept in Version History.")
        }
    }

    @ViewBuilder private var content: some View {
        switch version.path.kind {
        case .note:
            let title = (version.content["title"]?.scalarText ?? "").orUntitled()
            Text(title).font(.title2.bold())
            Text(LockedText.isLocked(version.content.body) ? String(localized: "This version is locked.") : PlainText.from(markdown: version.content.body))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .todo:
            let todo = Todo(file: version.content, fallbackID: version.path.id)
            Text(todo.title.orUntitled()).font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                field("Status", Text(todo.status.label))
                field("Priority", Text(todo.priority.label))
                if let start = todo.start { field("When", Text(start.displayText)) }
                if let deadline = todo.deadline { field("Deadline", Text(deadline.displayText)) }
                if todo.someday { field("Someday", Text("Yes")) }
                if !todo.tags.isEmpty { field("Tags", Text(todo.tags.map { "#\($0)" }.joined(separator: " "))) }
                if !todo.reminders.isEmpty { field("Reminders", Text("\(todo.reminders.count)")) }
            }
            .font(.callout)
            if !todo.body.isEmpty {
                Text(todo.body).textSelection(.enabled)
            }
            if !todo.comments.isEmpty {
                Text("Comments").font(.headline)
                ForEach(todo.comments) { comment in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(comment.text).textSelection(.enabled)
                        Text(comment.created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        default:
            Text(RecordCodec.encodeString(version.content, kind: version.path.kind))
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func field(_ label: LocalizedStringKey, _ value: Text) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            value
        }
    }
}
