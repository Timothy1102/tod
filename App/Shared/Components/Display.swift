import NotebookCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension PlanDate {
    /// "Today", "Tomorrow", "Fri", "21 Dec", "21 Dec 2027", plus the time if there is one.
    var displayText: String {
        let today = LocalDate.today()
        let date = day.startOfDay()
        var text: String
        switch day {
        case today: text = String(localized: "Today")
        case today.adding(days: 1): text = String(localized: "Tomorrow")
        case today.adding(days: -1): text = String(localized: "Yesterday")
        case today.adding(days: 2)...today.adding(days: 6): text = date.formatted(.dateTime.weekday(.abbreviated))
        default:
            text = day.year == today.year
                ? date.formatted(.dateTime.day().month(.abbreviated))
                : date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        if time != nil {
            text += " " + instant().formatted(date: .omitted, time: .shortened)
        }
        return text
    }
}

extension TodoStatus {
    var label: LocalizedStringKey {
        switch self {
        case .todo: "To Do"
        case .inProgress: "In Progress"
        case .done: "Done"
        case .cancelled: "Cancelled"
        }
    }
}

extension Priority {
    var label: LocalizedStringKey {
        switch self {
        case .none: "None"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }

    var title: String {
        switch self {
        case .none: String(localized: "No Priority")
        case .low: String(localized: "Low Priority")
        case .medium: String(localized: "Medium Priority")
        case .high: String(localized: "High Priority")
        }
    }

    var marks: String {
        switch self {
        case .none: ""
        case .low: "!"
        case .medium: "!!"
        case .high: "!!!"
        }
    }

    var color: Color {
        switch self {
        case .none: .secondary
        case .low: .blue
        case .medium: .orange
        case .high: .red
        }
    }
}

enum NoteSort: String, CaseIterable, Identifiable {
    case edited, created, title
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .edited: "Date Edited"
        case .created: "Date Created"
        case .title: "Title"
        }
    }
}

extension String {
    /// The display title for a record whose title may be empty.
    func orUntitled(_ fallback: String = String(localized: "Untitled")) -> String {
        trimmingCharacters(in: .whitespaces).isEmpty ? fallback : self
    }
}

/// "5 minutes ago", kept true while it is on screen: the menu bar popup keeps its views for days.
struct RelativeDateText: View {
    let date: Date
    /// Puts the time into a sentence, such as "Edited …".
    var sentence: (String) -> String = { $0 }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Text(verbatim: sentence(date.formatted(.relative(presentation: .named))))
        }
    }
}

/// A colour that gives way to the row's text colour on a selected row, where it couldn't be read.
struct ReadableOnSelection<Style: ShapeStyle>: ViewModifier {
    let style: Style
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(style))
    }
}

/// "Copy Link": puts the record's `notebook://` link on the clipboard, to paste into another note,
/// a calendar event, a Shortcut or another app.
struct CopyLinkButton: View {
    let item: DetailItem
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Copy Link", systemImage: "link") {
            let url = model.link(to: item)
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            #else
            UIPasteboard.general.url = url
            #endif
        }
    }
}
