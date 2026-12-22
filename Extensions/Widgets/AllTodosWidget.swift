import AppIntents
import NotebookShared
import SwiftUI
import WidgetKit

// Every open todo, whatever its date, grouped by project. Editing the widget narrows it to one project.

/// A project, chosen when editing the widget (from the app's snapshot).
struct ProjectChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Project")
    static let defaultQuery = ProjectChoiceQuery()

    var id: String
    var title: String

    /// The default, and the way back from one project.
    static var all: ProjectChoice { ProjectChoice(id: "", title: String(localized: "All Projects")) }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title.isEmpty ? String(localized: "Untitled") : title)")
    }
}

struct ProjectChoiceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProjectChoice] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ProjectChoice] {
        [.all] + (WidgetSnapshot.load()?.projects ?? []).map { ProjectChoice(id: $0.id, title: $0.title) }
    }

    func defaultResult() async -> ProjectChoice? { .all }
}

struct AllTodosConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "All Todos"
    static let description = IntentDescription("Shows your open todos, from every project or from one.")

    @Parameter(title: "Project")
    var project: ProjectChoice?

    /// The one project to show; nil for all of them.
    var onlyProject: ProjectChoice? { project.flatMap { $0.id.isEmpty ? nil : $0 } }
}

struct AllTodosEntry: TimelineEntry {
    let base: NotebookEntry
    let project: ProjectChoice?

    var date: Date { base.date }
    var groups: [WidgetSnapshot.Group] { base.snapshot?.groups(projectID: project?.id, hiding: base.hidden) ?? [] }
}

struct AllTodosProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AllTodosEntry {
        AllTodosEntry(base: .preview, project: nil)
    }

    func snapshot(for configuration: AllTodosConfiguration, in context: Context) async -> AllTodosEntry {
        let entry = AllTodosEntry(base: .load(), project: configuration.onlyProject)
        return context.isPreview && entry.base.snapshot == nil ? placeholder(in: context) : entry
    }

    func timeline(for configuration: AllTodosConfiguration, in context: Context) async -> Timeline<AllTodosEntry> {
        // A new entry each midnight, so "Today" and "Overdue" stay right.
        let days = dailyTimeline { NotebookEntry.load(at: $0) }
        return Timeline(entries: days.entries.map { AllTodosEntry(base: $0, project: configuration.onlyProject) }, policy: .atEnd)
    }
}

struct AllTodosWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.allTodos, intent: AllTodosConfiguration.self, provider: AllTodosProvider()) { entry in
            AllTodosView(entry: entry)
                .containerBackground(for: .widget) { WidgetCanvas() }
        }
        .configurationDisplayName("All Todos")
        .description("Every open todo, by project. Edit the widget to show just one project.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLargePortrait])
    }
}

struct AllTodosView: View {
    let entry: AllTodosEntry

    var body: some View {
        let groups = entry.groups
        let total = groups.reduce(0) { $0 + $1.todos.count }
        VStack(alignment: .leading, spacing: 7) {
            header(total: total)
            if entry.base.snapshot?.hasFolder == false {
                Text("Open Tod and choose your folder.").font(.caption).foregroundStyle(.secondary)
            } else if total == 0 {
                Text("Nothing to do.").font(.callout).foregroundStyle(.secondary)
            } else {
                // As many rows as fit.
                ViewThatFits(in: .vertical) {
                    ForEach(Array((1...min(total, 24)).reversed()), id: \.self) { rows(groups, limit: $0, total: total) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func header(total: Int) -> some View {
        HStack {
            Link(destination: appLink(.list("anytime"))) {
                Label(title, systemImage: "checklist")
                    .font(.headline)
                    .foregroundStyle(Color(.accent))
                    .lineLimit(1)
            }
            Text("\(total)").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Link(destination: appLink(.newTodo)) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color(.accent))
            }
            .accessibilityLabel(Text("Add Todo"))
        }
    }

    private var title: String {
        guard let project = entry.project else { return String(localized: "All Todos") }
        // The name as it is now, not as it was when the widget was set up.
        let name = entry.base.snapshot?.projects?.first { $0.id == project.id }?.title ?? project.title
        return name.isEmpty ? String(localized: "Untitled") : name
    }

    private func rows(_ groups: [WidgetSnapshot.Group], limit: Int, total: Int) -> some View {
        var room = limit
        var shown: [WidgetSnapshot.Group] = []
        for var group in groups where room > 0 {
            group.todos = Array(group.todos.prefix(room))
            room -= group.todos.count
            shown.append(group)
        }
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(shown) { group in
                if entry.project == nil {
                    Text(heading(group.project)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                }
                ForEach(group.todos) { todo in
                    TodoRow(todo: todo, day: entry.base.day, compact: false, showsProject: false)
                }
            }
            if total > limit {
                Text("+\(total - limit) more").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func heading(_ project: WidgetSnapshot.Project?) -> String {
        guard let project else { return String(localized: "No Project") }
        return project.title.isEmpty ? String(localized: "Untitled") : project.title
    }
}
