import AppIntents
import NotebookShared
import SwiftUI
import WidgetKit

@main
struct NotebookWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        AllTodosWidget()
        QuickAddWidget()
        PinnedNoteWidget()
        NewTodoControl()
        NewNoteControl()
    }
}

// MARK: - Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.today, provider: NotebookProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetCanvas() }
        }
        .configurationDisplayName("Today")
        .description("Today’s todos. Tap a circle to complete one. The biggest size also shows upcoming ones.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLargePortrait,
                            .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    let entry: NotebookEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(inlineText, systemImage: "star")
                .widgetURL(appLink(.list("today")))
        case .accessoryRectangular:
            rectangular
        default:
            list
        }
    }

    private var inlineText: String {
        let n = entry.today.count
        return n == 0 ? String(localized: "Nothing due today") : String(localized: "\(n) today")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Today · \(entry.today.count)").font(.headline).widgetAccentable()
            ForEach(entry.today.prefix(2)) { todo in
                Text(todo.title.isEmpty ? String(localized: "Untitled") : todo.title).font(.caption).lineLimit(1)
            }
            if entry.today.isEmpty {
                Text("Nothing due").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(appLink(.list("today")))
    }

    private var maxRows: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 4
        default: 10
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
            HStack {
                Link(destination: appLink(.list("today"))) {
                    Label("Today", systemImage: "star.fill")
                        .font(.headline)
                        .foregroundStyle(Color(.accent))
                }
                Spacer()
                Link(destination: appLink(.newTodo)) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color(.accent))
                }
                .accessibilityLabel(Text("Add Todo"))
            }
            if entry.snapshot?.hasFolder == false {
                Text("Open Tod and choose your folder.").font(.caption).foregroundStyle(.secondary)
            } else if family == .systemExtraLargePortrait, !(entry.today.isEmpty && entry.upcoming.isEmpty) {
                fullPage
            } else if entry.today.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing for today.").font(.callout).foregroundStyle(.secondary)
                if let inbox = entry.snapshot?.inboxCount, inbox > 0 {
                    Text("\(inbox) in the Inbox").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ForEach(entry.today.prefix(maxRows)) { todo in
                    TodoRow(todo: todo, day: entry.day, compact: family == .systemSmall)
                }
                if entry.today.count > maxRows {
                    Text("+\(entry.today.count - maxRows) more").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// The full-page size: today's todos, then upcoming ones, as many rows as fit.
    private var fullPage: some View {
        let most = min(entry.today.count + entry.upcoming.count, 24)
        return ViewThatFits(in: .vertical) {
            ForEach(Array((1...max(most, 1)).reversed()), id: \.self) { rows(limit: $0) }
        }
    }

    private func rows(limit: Int) -> some View {
        let today = entry.today.prefix(limit)
        let upcoming = entry.upcoming.prefix(limit - today.count)
        let more = entry.today.count + entry.upcoming.count - today.count - upcoming.count
        return VStack(alignment: .leading, spacing: 7) {
            if entry.today.isEmpty {
                Text("Nothing for today.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(today) { todo in
                TodoRow(todo: todo, day: entry.day, compact: false)
            }
            if !upcoming.isEmpty {
                Text("Upcoming").font(.headline).foregroundStyle(.secondary).padding(.top, 6)
                ForEach(upcoming) { todo in
                    TodoRow(todo: todo, day: entry.day, compact: false)
                }
            }
            if more > 0 {
                Text("+\(more) more").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// The app icon's violet, faintly, behind every widget.
struct WidgetCanvas: View {
    var body: some View {
        LinearGradient(colors: [Color(.widgetTop), Color(.widgetBottom)], startPoint: .top, endPoint: .bottom)
    }
}

/// A label with its icon in the app's violet.
struct AccentIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: { configuration.icon.foregroundStyle(Color(.accent)) }
    }
}

struct TodoRow: View {
    let todo: WidgetSnapshot.Todo
    let day: String
    let compact: Bool
    /// False under a project's own heading, where the date says "Today" instead.
    var showsProject = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(intent: CompleteTodoFromWidgetIntent(todoID: todo.id)) {
                Image(systemName: "circle")
                    .foregroundStyle(todo.priority == 3 ? .red : todo.priority == 2 ? .orange : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Complete \(todo.title)"))
            Link(destination: appLink(.todo(todo.id))) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(todo.title.isEmpty ? String(localized: "Untitled") : todo.title)
                        .font(compact ? .caption : .subheadline)
                        .lineLimit(1)
                    if !compact, let detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(todo.isOverdue(day) ? .red : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var detail: String? {
        var parts: [String] = []
        if todo.isOverdue(day) { parts.append(String(localized: "Overdue")) }
        if !todo.isToday(day), let date = todo.firstDay.flatMap(Self.date) {
            parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        if !showsProject {
            if todo.isToday(day), !todo.isOverdue(day) { parts.append(String(localized: "Today")) }
            if todo.someday == true { parts.append(String(localized: "Someday")) }
        }
        if let time = todo.time { parts.append(time) }
        if showsProject, let project = todo.project { parts.append(project) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// `YYYY-MM-DD` in the current calendar.
    private static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}

// MARK: - Quick add (Home and Lock Screen)

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.quickAdd, provider: NotebookProvider()) { entry in
            QuickAddWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetCanvas() }
        }
        .configurationDisplayName("Quick Add")
        .description("Opens Tod ready to type a todo.")
        .supportedFamilies([.accessoryCircular, .systemSmall])
    }
}

struct QuickAddWidgetView: View {
    let entry: NotebookEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "plus").font(.title.weight(.semibold)).widgetAccentable()
                }
            } else {
                VStack(alignment: .leading) {
                    Image(systemName: "plus.circle.fill").font(.largeTitle).foregroundStyle(Color(.accent))
                    Spacer()
                    Text("New Todo").font(.headline)
                    Text("\(entry.today.count) today").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(appLink(.newTodo))
        .accessibilityLabel(Text("New Todo"))
    }
}

// MARK: - Pinned note

/// A pinned note, chosen when editing the widget (from the app's snapshot).
struct PinnedNoteChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Pinned Note")
    static let defaultQuery = PinnedNoteQuery()

    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title.isEmpty ? String(localized: "Untitled") : title)")
    }
}

struct PinnedNoteQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PinnedNoteChoice] {
        let notes = WidgetSnapshot.load()?.pinnedNotes ?? []
        return notes.filter { identifiers.contains($0.id) }.map { PinnedNoteChoice(id: $0.id, title: $0.title) }
    }

    func suggestedEntities() async throws -> [PinnedNoteChoice] {
        (WidgetSnapshot.load()?.pinnedNotes ?? []).map { PinnedNoteChoice(id: $0.id, title: $0.title) }
    }
}

struct PinnedNoteConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Pinned Note"
    static let description = IntentDescription("Shows one of your pinned notes.")

    @Parameter(title: "Note")
    var note: PinnedNoteChoice?
}

struct PinnedNoteEntry: TimelineEntry {
    let date: Date
    let note: WidgetSnapshot.Note?
    let hasPinned: Bool
}

struct PinnedNoteProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PinnedNoteEntry {
        PinnedNoteEntry(date: .now, note: NotebookEntry.preview.snapshot?.pinnedNotes.first, hasPinned: true)
    }

    func snapshot(for configuration: PinnedNoteConfiguration, in context: Context) async -> PinnedNoteEntry {
        let entry = entry(configuration)
        return context.isPreview && entry.note == nil ? placeholder(in: context) : entry
    }

    func timeline(for configuration: PinnedNoteConfiguration, in context: Context) async -> Timeline<PinnedNoteEntry> {
        Timeline(entries: [entry(configuration)], policy: .never)
    }

    private func entry(_ configuration: PinnedNoteConfiguration) -> PinnedNoteEntry {
        let pinned = WidgetSnapshot.load()?.pinnedNotes ?? []
        // The chosen note, or the most recently edited pinned note.
        let note = configuration.note.flatMap { c in pinned.first { $0.id == c.id } } ?? pinned.first
        return PinnedNoteEntry(date: .now, note: note, hasPinned: !pinned.isEmpty)
    }
}

struct PinnedNoteWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.pinnedNote, intent: PinnedNoteConfiguration.self, provider: PinnedNoteProvider()) { entry in
            PinnedNoteView(entry: entry)
                .containerBackground(for: .widget) { WidgetCanvas() }
        }
        .configurationDisplayName("Pinned Note")
        .description("One of your pinned notes, a tap away.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PinnedNoteView: View {
    let entry: PinnedNoteEntry

    var body: some View {
        if let note = entry.note {
            VStack(alignment: .leading, spacing: 6) {
                Label(note.title.isEmpty ? String(localized: "Untitled") : note.title, systemImage: "pin.fill")
                    .labelStyle(AccentIconLabelStyle())
                    .font(.headline)
                    .lineLimit(2)
                Text(note.preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(appLink(.note(note.id)))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "pin").font(.title2).foregroundStyle(.secondary)
                Text(entry.hasPinned ? "This note is no longer pinned." : "Pin a note in Tod to show it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(appLink(.list("today")))
        }
    }
}

// MARK: - Control Center / Lock Screen / Action Button controls

struct NewTodoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NewTodoControl") {
            ControlWidgetButton(action: OpenNotebookLinkIntent(.newTodo)) {
                Label("New Todo", systemImage: "checklist")
            }
        }
        .displayName("New Todo")
        .description("Opens Tod ready to type a todo.")
    }
}

struct NewNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NewNoteControl") {
            ControlWidgetButton(action: OpenNotebookLinkIntent(.newNote)) {
                Label("New Note", systemImage: "note.text.badge.plus")
            }
        }
        .displayName("New Note")
        .description("Opens a new note in Tod.")
    }
}
