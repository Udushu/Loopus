import SwiftUI

// MARK: - Type

extension View {
    /// Plate label: 11 pt semibold, uppercase, +0.08 em, secondary ink. Sits above values, never above titles.
    func plateLabel() -> some View {
        modifier(PlateLabelStyle())
    }
}

private struct PlateLabelStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.caption2.weight(.semibold))
            .tracking(0.9)
            .textCase(.uppercase)
            .foregroundStyle(theme.ink2)
    }
}

// MARK: - Rules and hatching

/// A one-pixel rule in the hairline colour.
struct Hairline: View {
    enum Axis { case horizontal, vertical }

    var axis: Axis = .horizontal
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let px = 1 / displayScale
        Rectangle()
            .fill(theme.hair)
            .frame(width: axis == .vertical ? px : nil, height: axis == .horizontal ? px : nil)
            .accessibilityHidden(true)
    }
}

/// Diagonal hatching for missing data and the low and high bands. Colour never carries meaning alone.
struct Hatch: View {
    var color: Color
    /// Distance between lines, in points.
    var spacing: CGFloat = 4
    var lineWidth: CGFloat = 1
    /// `true` draws "/", `false` draws "\". Low and high hatch in opposite directions.
    var rising = true

    var body: some View {
        Canvas { context, size in
            context.stroke(Self.path(in: size, spacing: spacing, rising: rising), with: .color(color), lineWidth: lineWidth)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    /// The lines for an area of this size, from its top left corner. Clip them to the area.
    nonisolated static func path(in size: CGSize, spacing: CGFloat, rising: Bool) -> Path {
        var path = Path()
        let span = size.width + size.height
        var x = -size.height
        while x < span {
            if rising {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
            } else {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x + size.height, y: size.height))
            }
            x += spacing * 1.4142
        }
        return path
    }
}

/// Missing-data hatching: 45°, 1 pt lines, 4 pt apart, secondary ink at about 35 %.
struct MissingHatch: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Hatch(color: theme.ink2.opacity(0.35))
    }
}

// MARK: - Demo marker

/// Quiet marker that the data is synthetic. Required on every screen that shows data.
/// Shows only in demo mode.
struct DemoBadge: View {
    @Environment(\.theme) private var theme
    @Environment(LiveData.self) private var store

    var body: some View {
        if store.isDemo {
        Text("Demo · synthetic data, not a real person")
            .plateLabel()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.hair, lineWidth: 1))
            .accessibilityLabel("Demo. Synthetic data, not a real person.")
            .accessibilityIdentifier("demoBadge")
        }
    }
}

// MARK: - Ruled strip

struct StripCell: Identifiable {
    let label: String
    let value: String
    var unit: String? = nil
    var note: String? = nil
    /// Spoken form when the visual text would read badly (for example a minus sign).
    var spoken: String? = nil

    var id: String { label }
}

/// Two to four equal columns between hairlines, separated by vertical hairlines. No box, no fill.
/// At accessibility text sizes the cells stack to two columns.
struct RuledStrip: View {
    let cells: [StripCell]
    /// Cells per row. All in one row when nil.
    var perRow: Int? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? min(2, cells.count) : min(perRow ?? cells.count, cells.count)
        let rows = stride(from: 0, to: cells.count, by: max(1, columns)).map {
            Array(cells[$0..<min($0 + columns, cells.count)])
        }
        VStack(spacing: 0) {
            Hairline()
            ForEach(rows.indices, id: \.self) { r in
                if r > 0 { Hairline() }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<columns, id: \.self) { c in
                        if c > 0 { Hairline(axis: .vertical) }
                        if c < rows[r].count {
                            StripCellView(cell: rows[r][c], leading: c == 0 ? 0 : 12)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Hairline()
        }
    }
}

private struct StripCellView: View {
    let cell: StripCell
    let leading: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 3))
        VStack(alignment: .leading, spacing: 3) {
            Text(cell.label).plateLabel()
            layout {
                Text(cell.value)
                    .font(.title2)
                    .monospacedDigit()
                    // A number never breaks over two lines. Values with words may.
                    .lineLimit(cell.value.contains(" ") ? nil : 1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(theme.ink)
                if let unit = cell.unit {
                    Text(unit).font(.footnote).foregroundStyle(theme.ink2)
                }
            }
            if let note = cell.note {
                Text(note).font(.footnote).foregroundStyle(theme.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, leading)
        .padding(.trailing, 6)
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.label)
        .accessibilityValue(spokenValue)
    }

    private var spokenValue: String {
        let value = cell.spoken ?? [cell.value, cell.unit].compactMap { $0 }.joined(separator: " ")
        return [value, cell.note].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Report parts (Reports and Insulin)

struct SectionTitle: View {
    let title: String
    var caption: String? = nil
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                heading
                if let caption { Text(caption).plateLabel() }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                heading
                Spacer()
                if let caption { Text(caption).plateLabel() }
            }
        }
    }

    private var heading: some View {
        Text(title).font(.title3.weight(.semibold)).foregroundStyle(theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

struct DetailRow<Destination: View>: View {
    let title: String
    var value: String? = nil
    let id: String
    @ViewBuilder let destination: () -> Destination
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                Text(title).foregroundStyle(theme.ink)
                Spacer()
                if let value { Text(value).foregroundStyle(theme.ink2) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        Hairline()
    }
}

/// A chevron that steps to the item before or after. 44 pt.
struct StepButton: View {
    let systemImage: String
    let label: String
    let isPossible: Bool
    let id: String
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(isPossible ? theme.ink : theme.hair)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isPossible)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// Picks whole local days for a custom report window.
struct CustomWindowSheet: View {
    @Binding var first: Date
    @Binding var last: Date
    let onShow: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("First day", selection: $first, in: ...Date.now, displayedComponents: .date)
                DatePicker("Last day", selection: $last, in: min(first, .now)...Date.now, displayedComponents: .date)
                Text("Whole days in \(TimeZone.current.identifier). The last day ends now if it is today.")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
            .plateList()
            .navigationTitle("Custom window")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        onShow()
                        dismiss()
                    }
                    .accessibilityIdentifier("customWindowShow")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Note

/// Status, offline and error note: a hairline above, an icon, a bold line and a footnote. No box, no fill.
struct NoteView: View {
    enum Kind { case warning, error }

    let kind: Kind
    let systemImage: String
    let title: String
    let detail: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 20))
                    .foregroundStyle(kind == .warning ? theme.high : theme.low)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.bold)).foregroundStyle(theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(theme.ink2)
                }
            }
            .padding(.vertical, 10)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons

/// Primary: ink fill, ground text, 50 pt high, 12 pt radius.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.ground)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(theme.ink, in: RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Secondary: one-pixel ink outline.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? theme.ink : theme.ink2)
            .frame(maxWidth: .infinity, minHeight: 50)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isEnabled ? theme.ink : theme.hair, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Screen chrome

extension View {
    /// Ground background for a scrolling screen.
    func groundBackground() -> some View {
        modifier(GroundBackground())
    }

    /// Ground background for a `Form` or `List`. Give each section `plateRows()`.
    func plateList() -> some View {
        modifier(PlateList())
    }
}

private struct GroundBackground: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content.background(theme.ground.ignoresSafeArea())
    }
}

private struct PlateList: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(theme.ground.ignoresSafeArea())
    }
}

extension View {
    /// Plate background for the rows of a grouped list section.
    func plateRows() -> some View {
        modifier(PlateRows())
    }
}

private struct PlateRows: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content.listRowBackground(theme.plate)
    }
}
