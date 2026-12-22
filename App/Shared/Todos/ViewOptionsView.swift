import NotebookCore
import NotebookData
import SwiftUI

/// The toolbar button for layout, grouping, order and quick filters: a popover on the Mac, a sheet on iPhone.
struct ViewOptionsButton: View {
    let selection: ListSelection
    let usualSort: FilterSort
    @Environment(AppModel.self) private var model
    @State private var isShown = false

    var body: some View {
        let options = model.views[selection]
        Button {
            isShown = true
        } label: {
            Label("View Options", systemImage: options.layout.symbol)
                // Something narrows the list down.
                .foregroundStyle(options.isFiltering ? AnyShapeStyle(model.appearance.accentColor) : AnyShapeStyle(.primary))
        }
        .help("Layout, sorting and filters")
        .accessibilityValue(options.isCustomized ? Text("Customized") : Text(options.layout.label))
        #if os(macOS)
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            ViewOptionsPanel(selection: selection, usualSort: usualSort, options: model.views.binding(selection))
                .frame(width: 320)
                .fixedSize(horizontal: false, vertical: true)
        }
        #else
        .sheet(isPresented: $isShown) {
            SheetFrame(title: "View Options") {
                ViewOptionsPanel(selection: selection, usualSort: usualSort, options: model.views.binding(selection))
            }
        }
        #endif
    }
}

/// Layout tiles, then what applies to that layout. A dot marks what differs from the usual look.
struct ViewOptionsPanel: View {
    let selection: ListSelection
    let usualSort: FilterSort
    @Binding var options: TodoViewOptions
    @Environment(AppModel.self) private var model

    var body: some View {
        CardForm {
            Section {
                HStack(spacing: 8) {
                    ForEach(selection.layouts, id: \.self) { layout in
                        LayoutTile(layout: layout, isSelected: options.layout == layout) { options.layout = layout }
                    }
                }
                #if os(iOS)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                #endif
            }
            Section {
                Toggle(isOn: completed) { label("Completed Todos", changed: options.showsCompleted != nil) }
            }
            if options.layout != .calendar {
                Section("Sort") {
                    Picker(selection: grouping) {
                        ForEach(selection.groupings(for: options.layout), id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        label(options.layout == .board ? "Columns" : "Group By", changed: isGrouped)
                    }
                    Picker(selection: sort) {
                        ForEach(selection.sorts, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        label("Sort By", changed: options.sort != nil)
                    }
                    if let directions = sort.wrappedValue.directions {
                        Picker(selection: $options.reversed) {
                            Text(directions.usual).tag(false)
                            Text(directions.reversed).tag(true)
                        } label: {
                            label("Direction", changed: options.reversed)
                        }
                    }
                }
            }
            Section("Filter") {
                Picker(selection: $options.dates) {
                    ForEach(TodoFilter.Dates.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    label("Date", changed: options.dates != .any)
                }
                choices("Priority", changed: !options.priorities.isEmpty,
                        summary: options.priorities.sorted().reversed().map(\.title)) {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Toggle(isOn: Binding(
                            get: { options.priorities.contains(p) },
                            set: { if $0 { options.priorities.insert(p) } else { options.priorities.remove(p) } }
                        )) { Text(p.label) }
                    }
                }
                let tags = tagChoices
                if !tags.isEmpty {
                    choices("Tag", changed: !options.tags.isEmpty, summary: options.tags.map { "#\($0)" }) {
                        ForEach(tags, id: \.self) { tag in
                            Toggle("#\(tag)", isOn: Binding(
                                get: { options.tags.contains(tag) },
                                set: { on in
                                    options.tags.removeAll { $0 == tag }
                                    if on { options.tags.append(tag) }
                                }
                            ))
                        }
                    }
                }
            }
            if options.isCustomized {
                Section {
                    Button("Reset All", systemImage: "arrow.counterclockwise", role: .destructive) { options.reset() }
                        #if os(macOS)
                        .buttonStyle(.borderless)
                        #endif
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .scrollDisabled(true)
        #else
        .contentMargins(.top, 8, for: .scrollContent)
        #endif
        .animation(.snappy(duration: 0.2), value: options)
    }

    private func label(_ title: LocalizedStringKey, changed: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if changed {
                Circle().fill(model.appearance.accentColor).frame(width: 6, height: 6)
                    .accessibilityLabel(Text("Changed"))
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    /// A row whose menu ticks any number of values.
    @ViewBuilder
    private func choices(_ title: LocalizedStringKey, changed: Bool, summary: [String], @ViewBuilder _ items: () -> some View) -> some View {
        let value = summary.isEmpty ? String(localized: "All") : summary.formatted(.list(type: .or, width: .narrow))
        #if os(iOS)
        // Looks and works like the pickers around it: a tap anywhere in the row opens the menu. The menu lies over
        // the row, because a menu's own label disappears while it is open.
        HStack(spacing: 5) {
            label(title, changed: changed)
            Spacer()
            Text(value).lineLimit(1).foregroundStyle(.secondary)
            Image(systemName: "chevron.up.chevron.down").font(.subheadline).imageScale(.small).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
        .overlay {
            Menu(content: items) {
                Color.clear.contentShape(Rectangle())
            }
            .menuActionDismissBehavior(.disabled)
            .accessibilityLabel(Text(title))
            .accessibilityValue(value)
        }
        #else
        LabeledContent {
            Menu(value, content: items).fixedSize(horizontal: false, vertical: true)
        } label: {
            label(title, changed: changed)
        }
        #endif
    }

    private var isGrouped: Bool { (options.layout == .board ? options.boardGrouping : options.listGrouping) != nil }

    private var grouping: Binding<TodoViewOptions.Grouping> {
        Binding(get: { options.grouping(in: selection) }, set: { options.setGrouping($0, in: selection) })
    }

    /// Another order starts in its usual direction.
    private var sort: Binding<FilterSort> {
        Binding(get: { options.sort ?? usualSort }, set: { new in
            options.sort = new == usualSort ? nil : new
            options.reversed = false
        })
    }

    private var completed: Binding<Bool> {
        let usual = options.layout == .board && options.grouping(in: selection) == .status
        return Binding(get: { options.showsCompleted ?? usual }, set: { options.showsCompleted = $0 == usual ? nil : $0 })
    }

    /// Chosen tags stay in the menu even when no record has them any more.
    private var tagChoices: [String] {
        let known = model.stats.tags.map(\.name)
        return known + options.tags.filter { !known.contains($0) }
    }
}

private struct LayoutTile: View {
    let layout: TodoViewOptions.Layout
    let isSelected: Bool
    let choose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        let accent = model.appearance.accentColor
        Button(action: choose) {
            VStack(spacing: 6) {
                Image(systemName: layout.symbol).font(.title2).frame(minHeight: 26)
                Text(layout.label).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
            }
            // Three tiles in a row can only grow so far.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 4)
            .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isSelected ? accent.opacity(0.12) : Color.primary.opacity(isHovered ? 0.08 : 0.04), in: shape)
            .overlay(shape.strokeBorder(isSelected ? accent : .clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shape: RoundedRectangle {
        #if os(iOS)
        // As round as the form's rows, which clip the outer tiles.
        RoundedRectangle(cornerRadius: 24)
        #else
        RoundedRectangle(cornerRadius: 10)
        #endif
    }
}

/// The quick filters in effect, above the list, board or calendar. A click on one removes it.
struct ActiveFilterBar: View {
    @Binding var options: TodoViewOptions
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if options.dates != .any {
                    chip(Text(options.dates.label), "calendar") { options.dates = .any }
                }
                ForEach(options.priorities.sorted().reversed(), id: \.self) { p in
                    chip(Text(p.title), "exclamationmark") { options.priorities.remove(p) }
                }
                ForEach(options.tags, id: \.self) { tag in
                    chip(Text(tag), "number") { options.tags.removeAll { $0 == tag } }
                }
                Button("Clear") { options.clearFilters() }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            // On the row: on the scroll view it would hide the buttons from VoiceOver.
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Filters"))
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
        .animation(.snappy(duration: 0.2), value: options)
    }

    private func chip(_ text: Text, _ symbol: String, remove: @escaping () -> Void) -> some View {
        let accent = model.appearance.accentColor
        return Button(action: remove) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                text
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(accent)
            .background(accent.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Removes this filter"))
    }
}
