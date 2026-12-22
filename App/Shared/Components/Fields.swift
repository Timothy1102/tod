import NotebookCore
import SwiftUI

/// A text field (or multi-line editor) that commits to the index after a short pause in typing.
///
/// It keeps its own copy of the text while you type. When the stored value changes, it tells
/// its own saves coming back (ignored: you may have typed more since) from changes made
/// elsewhere, such as sync (adopted, unless you have unsaved typing, which then wins).
struct DraftText: View {
    /// `title` wraps like `multiline`, but Return ends it instead of starting a new line.
    enum Style { case field, title, multiline, editor }

    let value: String
    var prompt: LocalizedStringKey = ""
    var style: Style = .field
    var focus: FocusState<Bool>.Binding?
    let commit: (String) -> Void

    @State private var text: String
    /// The value the text was last in agreement with: adopted from the store or committed to it.
    @State private var base: String
    /// Recent commits, so their echoes from the store are not mistaken for outside changes.
    @State private var recentCommits: [String] = []
    @State private var pending: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.labelsVisibility) private var labels

    init(value: String, prompt: LocalizedStringKey = "", style: Style = .field, focus: FocusState<Bool>.Binding? = nil,
         commit: @escaping (String) -> Void) {
        self.value = value
        self.prompt = prompt
        self.style = style
        self.focus = focus
        self.commit = commit
        _text = State(initialValue: value)
        _base = State(initialValue: value)
    }

    var body: some View {
        // A Mac form shows the label beside the field. Where labels are hidden it has to be the placeholder.
        let placeholder = labels == .hidden ? Text(prompt) : nil
        Group {
            switch style {
            case .field:
                TextField(prompt, text: $text, prompt: placeholder)
            case .title:
                TextField(prompt, text: $text, prompt: placeholder, axis: .vertical)
                    .submitLabel(.done)
            case .multiline:
                TextField(prompt, text: $text, prompt: placeholder, axis: .vertical)
            case .editor:
                TextEditor(text: $text)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(prompt).foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
            }
        }
        .modifier(OptionalFocus(binding: focus))
        .onChange(of: value) { _, new in
            if recentCommits.contains(new) { return }
            // Changed elsewhere. Adopt it unless there is unsaved typing.
            if text == base { text = new }
            base = new
        }
        .onChange(of: text) { old, new in
            if style == .title, new.contains(where: \.isNewline) {
                // Return, in a field that wraps. Pasted lines are joined instead.
                let typed = new.count == old.count + 1
                text = typed ? old : new.split(whereSeparator: \.isNewline).joined(separator: " ")
                if typed { focus?.wrappedValue = false }
                return
            }
            guard new != base else { return }
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                flush()
            }
        }
        .onSubmit(flush)
        .onDisappear(perform: flush)
        .onChange(of: scenePhase) { _, phase in if phase != .active { flush() } }
    }

    private func flush() {
        pending?.cancel()
        pending = nil
        guard text != base else { return }
        base = text
        recentCommits = Array((recentCommits + [text]).suffix(4))
        commit(text)
    }
}

private struct OptionalFocus: ViewModifier {
    let binding: FocusState<Bool>.Binding?

    func body(content: Content) -> some View {
        if let binding { content.focused(binding) } else { content }
    }
}

/// Tag chips with an entry field. Typing a comma or pressing Return adds the tag.
struct TagsField: View {
    let tags: [String]
    var suggestions: [String] = []
    let onChange: ([String]) -> Void

    @State private var entry = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)")
                            Button {
                                onChange(tags.filter { $0 != tag })
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Remove tag \(tag)"))
                        }
                        .font(.callout)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.tint.opacity(0.12), in: Capsule())
                    }
                }
            }
            HStack {
                TextField("Add tag", text: $entry)
                    .onSubmit { add(entry) }
                    .onChange(of: entry) { _, new in
                        if new.contains(",") { add(new) }
                    }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                let unused = suggestions.filter { s in !tags.contains { $0.lowercased() == s.lowercased() } }
                if !unused.isEmpty {
                    Menu {
                        ForEach(unused, id: \.self) { s in Button("#\(s)") { onChange(tags + [s]) } }
                    } label: {
                        Image(systemName: "tag")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(Text("Existing tags"))
                }
            }
        }
    }

    private func add(_ raw: String) {
        let new = raw.split(separator: ",").map(String.init)
        entry = ""
        let merged = TagList.normalized(tags + new)
        if merged != tags { onChange(merged) }
    }
}

/// An optional date: "Add" when empty, a date picker with a remove button when set.
/// Editing the day keeps any time of day the value already had. With `allowsTime`, a time of day
/// can be added (and removed) too.
struct PlanDateField: View {
    let label: LocalizedStringKey
    let systemImage: String
    let value: PlanDate?
    var allowsTime = false
    let onChange: (PlanDate?) -> Void

    var body: some View {
        HStack {
            Label(label, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if let value {
                DatePicker(
                    label,
                    selection: Binding(
                        get: { value.day.startOfDay() },
                        set: { onChange(PlanDate(LocalDate($0), time: value.time)) }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                if let time = value.time {
                    if allowsTime {
                        DatePicker(
                            "Time",
                            selection: Binding(
                                get: { PlanDate(value.day, time: time).instant() },
                                set: { onChange(PlanDate(instant: $0).withDay(value.day)) }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    } else {
                        Text(time.description).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else if allowsTime {
                    Button {
                        onChange(PlanDate(value.day, time: LocalTime(hour: 9, minute: 0)))
                    } label: {
                        Image(systemName: "clock.badge.plus")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Add a time"))
                }
                Menu {
                    if allowsTime && value.time != nil {
                        Button("Remove Time", systemImage: "clock.badge.xmark") { onChange(PlanDate(value.day)) }
                    }
                    Button("Remove Date", systemImage: "xmark.circle", role: .destructive) { onChange(nil) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                } primaryAction: {
                    onChange(nil)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Remove date"))
            } else {
                Menu("Add") {
                    Button("Today") { onChange(PlanDate(.today())) }
                    Button("Tomorrow") { onChange(PlanDate(LocalDate.today().adding(days: 1))) }
                    if case .day(let d) = ScheduleChoice.weekend { Button("This Weekend") { onChange(PlanDate(d)) } }
                    if case .day(let d) = ScheduleChoice.nextWeek { Button("Next Week") { onChange(PlanDate(d)) } }
                }
                .fixedSize()
            }
        }
    }
}

extension PlanDate {
    func withDay(_ day: LocalDate) -> PlanDate { PlanDate(day, time: time) }
}

/// Lays children out in rows, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.indices {
                let size = size(of: subviews[i], within: bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// A child wider than a whole row wraps its own text instead of sticking out.
    private func size(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > width else { return ideal }
        let fitted = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: min(fitted.width, width), height: fitted.height)
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = size(of: subviews[i], within: width)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let r = rows.count - 1
            rows[r].width += rows[r].indices.isEmpty ? size.width : size.width + spacing
            rows[r].height = max(rows[r].height, size.height)
            rows[r].indices.append(i)
        }
        return rows
    }
}
