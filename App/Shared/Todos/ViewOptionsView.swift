import NotebookCore
import NotebookData
import SwiftUI

/// The toolbar button for layout, grouping and order: a popover on the Mac, a sheet on iPhone.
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
        }
        .help("Layout and sorting")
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

/// The list's filters, always in sight above its list, board or calendar.
struct QuickFilterBar: View {
    let selection: ListSelection
    @Binding var options: TodoViewOptions
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                menu("Date", "calendar", value: options.dates == .any ? nil : Text(options.dates.label)) {
                    Picker("Date", selection: $options.dates) {
                        ForEach(TodoFilter.Dates.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                menu("Priority", "exclamationmark", value: summary(options.priorities.sorted().reversed().map(\.title)), ticksSeveral: true) {
                    ForEach(Priority.allCases.reversed(), id: \.self) { p in
                        Toggle(isOn: Binding(
                            get: { options.priorities.contains(p) },
                            set: { if $0 { options.priorities.insert(p) } else { options.priorities.remove(p) } }
                        )) { Text(p.label) }
                    }
                }
                let tags = tagChoices
                if !tags.isEmpty {
                    menu("Tag", "number", value: summary(options.tags.map { "#\($0)" }), ticksSeveral: true) {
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
                completedChip
                if options.isFiltering {
                    Button("Clear") { options.clearFilters() }
                        .buttonStyle(.borderless)
                        .font(.callout)
                        .padding(.leading, 4)
                }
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

    /// A chip that opens a filter's choices. It names the filter until something is chosen, then the choice.
    private func menu(_ title: LocalizedStringKey, _ symbol: String, value: Text?, ticksSeveral: Bool = false,
                      @ViewBuilder items: () -> some View) -> some View {
        Menu {
            #if os(iOS)
            // The menu stays open, so several can be ticked in one go.
            items().menuActionDismissBehavior(ticksSeveral ? .disabled : .automatic)
            #else
            items()
            #endif
        } label: {
            chip(value ?? Text(title), symbol, isOn: value != nil, opensMenu: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(title))
        .accessibilityValue(value ?? Text("All"))
    }

    private var completedChip: some View {
        let isOn = completed.wrappedValue
        return Button { completed.wrappedValue.toggle() } label: {
            chip(Text("Completed"), isOn ? "checkmark.circle.fill" : "circle", isOn: isOn)
        }
        .buttonStyle(.plain)
        .help(isOn ? "Hide completed todos" : "Show completed todos")
        .accessibilityLabel(Text("Completed Todos"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func chip(_ text: Text, _ symbol: String, isOn: Bool, opensMenu: Bool = false) -> some View {
        let accent = model.appearance.accentColor
        return HStack(spacing: 5) {
            Image(systemName: symbol)
            text.lineLimit(1)
            if opensMenu {
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        #if os(iOS)
        .padding(.vertical, 7)
        #else
        .padding(.vertical, 5)
        #endif
        .foregroundStyle(isOn ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
        .background(isOn ? accent.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
        .contentShape(Capsule())
    }

    private func summary(_ values: [String]) -> Text? {
        values.isEmpty ? nil : Text(values.formatted(.list(type: .or, width: .narrow)))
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
