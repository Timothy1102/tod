import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// What quick-add recognised in the text, as removable chips. Removing a chip keeps those words
/// in the title (a misparse is one tap to fix).
struct QuickAddChips: View {
    let result: QuickAddResult
    let dismiss: ([String]) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(chips, id: \.field) { chip in
                Button {
                    dismiss(result.texts(for: chip.field))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: chip.symbol)
                        Text(chip.text)
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(chip.color)
                    .background(chip.color.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(chip.text). Remove"))
            }
        }
    }

    private struct Chip {
        var field: QuickAddResult.Field
        var symbol: String
        var text: String
        var color: Color
    }

    private var chips: [Chip] {
        var out: [Chip] = []
        if let start = result.start {
            out.append(Chip(field: .start, symbol: start.time == nil ? "calendar" : "bell", text: start.displayText, color: .orange))
        }
        if result.someday { out.append(Chip(field: .someday, symbol: "archivebox", text: String(localized: "Someday"), color: .brown)) }
        if let deadline = result.deadline {
            out.append(Chip(field: .deadline, symbol: "flag", text: String(localized: "Due \(deadline.displayText)"), color: .red))
        }
        if let rule = result.recurrence {
            out.append(Chip(field: .recurrence, symbol: "repeat", text: rule.displayText, color: .teal))
        }
        if let p = result.priority {
            out.append(Chip(field: .priority, symbol: "exclamationmark", text: p.title, color: p.color))
        }
        if let id = result.projectID {
            let title = (try? model.store.record(Project.self, id: id))?.title ?? ""
            out.append(Chip(field: .project, symbol: "folder", text: title.orUntitled(String(localized: "Untitled Project")), color: .blue))
        }
        for tag in result.tags {
            out.append(Chip(field: .tag(tag), symbol: "number", text: tag, color: model.appearance.accentColor))
        }
        return out
    }
}

/// The "When" choices as a sheet (iPhone swipe action): quick picks and a calendar.
struct ScheduleSheet: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var items: [TodoItem]
    @State private var day = Date.now

    init(todoID: String) {
        self.todoID = todoID
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        NavigationStack {
            CardList {
                Section {
                    choice("Today", "star.fill", .yellow, .today)
                    choice("Tomorrow", "sunrise.fill", .orange, .tomorrow)
                    choice("This Weekend", "sofa.fill", .blue, .weekend)
                    choice("Next Week", "calendar.badge.clock", model.appearance.accentColor, .nextWeek)
                    choice("Someday", "archivebox.fill", .brown, .someday)
                }
                Section {
                    DatePicker("Date", selection: $day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .onChange(of: day) { _, new in pick(.day(LocalDate(new))) }
                }
                if items.first?.start != nil || items.first?.someday == true {
                    Section {
                        Button("Clear Date", systemImage: "xmark.circle", role: .destructive) { pick(.clear) }
                    }
                }
            }
            .navigationTitle(items.first?.title.orUntitled() ?? "")
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            }
        }
        .onAppear { if let s = items.first?.startDate { day = s.day.startOfDay() } }
        .presentationDetents([.medium, .large])
    }

    private func choice(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ c: ScheduleChoice) -> some View {
        Button {
            pick(c)
        } label: {
            Label { Text(title).foregroundStyle(.primary) } icon: { Image(systemName: symbol).foregroundStyle(color) }
        }
    }

    private func pick(_ c: ScheduleChoice) {
        model.schedule(todoID, c)
        dismiss()
    }
}

/// "Completed “…” · Undo", floating at the bottom of the window for a few seconds.
struct CompletionToastView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let toast = model.completionToast {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Completed “\(toast.title)”").lineLimit(1)
                        if let next = toast.next {
                            Label("Next: \(next)", systemImage: "repeat")
                                .labelStyle(CompactLabelStyle())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("Undo") { model.reopen(toast.todoID, to: toast.before) }
                        .fontWeight(.semibold)
                        .buttonStyle(.borderless)
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: Capsule())
                // A long title must not make it touch the edges of the screen.
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.completionToast)
    }
}

extension View {
    /// Inline navigation title on iPhone; nothing on the Mac.
    func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
