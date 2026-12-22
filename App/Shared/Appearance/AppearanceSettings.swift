import NotebookEditor
import SwiftUI

extension EditorStyle.Design {
    var label: LocalizedStringKey {
        switch self {
        case .system: "San Francisco"
        case .serif: "New York (Serif)"
        case .mono: "SF Mono"
        case .rounded: "SF Rounded"
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .system: .default
        case .serif: .serif
        case .mono: .monospaced
        case .rounded: .rounded
        }
    }
}

/// Accent colour, light or dark, and how notes are set. Sections of a Form: the Mac's Settings and an iPhone sheet.
struct AppearanceSections: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var appearance = model.appearance
        Section {
            LabeledContent("Accent Color") { AccentPicker() }
            Picker("Light and Dark", selection: $appearance.scheme) {
                ForEach(SchemeChoice.allCases) { Text($0.label).tag($0) }
            }
        }
        Section {
            Picker("Font", selection: Binding(get: { appearance.noteFont }, set: { model.setNoteFont($0) })) {
                ForEach(EditorStyle.Design.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Stepper(value: $appearance.textSizeStep, in: Appearance.textSizeSteps) {
                LabeledContent("Text Size") {
                    Text("\(Int(appearance.editorStyle.size.rounded())) pt").monospacedDigit()
                }
            }
            .accessibilityValue(Text("\(Int(appearance.editorStyle.size.rounded())) points"))
            #if os(macOS)
            Picker("Line Width", selection: $appearance.lineWidth) {
                ForEach(LineWidth.allCases) { Text($0.label).tag($0) }
            }
            #endif
            sample
        } header: {
            Text("Notes")
        } footer: {
            Text("The accent color and font are the same on all your devices. The rest is for this device.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var sample: some View {
        let style = model.appearance.editorStyle
        return VStack(alignment: .leading, spacing: 6) {
            Text("The quick brown fox").font(.system(size: style.size * 1.32, weight: .bold, design: style.design.fontDesign))
            Text("jumps over the lazy dog. Xin chào, thế giới.").font(.system(size: style.size, design: style.design.fontDesign))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Sample of the note text"))
    }
}

/// A row of colour dots.
struct AccentPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        layout {
            ForEach(AccentChoice.allCases) { choice in
                let on = model.appearance.accent == choice
                Button {
                    model.setAccent(choice)
                } label: {
                    dot(choice)
                        .frame(width: size, height: size)
                        .overlay {
                            if on { Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white) }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(Text(choice.label))
                .accessibilityLabel(Text(choice.label))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// One row on the Mac, two rows on iPhone.
    private var layout: AnyLayout {
        #if os(macOS)
        AnyLayout(HStackLayout(spacing: 8))
        #else
        AnyLayout(DotGrid())
        #endif
    }

    @ViewBuilder private func dot(_ choice: AccentChoice) -> some View {
        if choice != .system, let color = choice.color {
            Circle().fill(color)
        } else {
            Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
        }
    }

    private var size: CGFloat {
        #if os(macOS)
        18
        #else
        28
        #endif
    }
}

#if os(iOS)
private struct DotGrid: Layout {
    private let spacing: CGFloat = 12
    private let columns = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let cell = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        let rows = CGFloat((subviews.count + columns - 1) / columns)
        let natural = CGFloat(columns) * cell.width + CGFloat(columns - 1) * spacing
        return CGSize(width: max(proposal.width ?? natural, natural), height: rows * cell.height + max(rows - 1, 0) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        let step = (bounds.width - cell.width) / CGFloat(columns - 1)
        for (i, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(i % columns) * step, y: bounds.minY + CGFloat(i / columns) * (cell.height + spacing)),
                       proposal: .unspecified)
        }
    }
}

/// "Appearance…" from the sync menu.
struct AppearanceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CardForm { AppearanceSections() }
                .navigationTitle("Appearance")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
