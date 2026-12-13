import DesignSystem
import Domain
import SwiftUI

/// Settings › Palette. A palette changes the neutrals, the accent and the range tints. Low and high stay fixed.
struct PaletteView: View {
    @AppStorage(SettingsKey.palette) private var palette = PaletteID.default
    @Environment(DemoStore.self) private var store
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                PaletteSpecimen(palette: palette, unit: store.unit)
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            }
            .plateRows()

            Section {
                ForEach(PaletteID.allCases) { p in
                    Button {
                        palette = p
                    } label: {
                        PaletteRow(palette: p, selected: p == palette)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(p.name), \(p.note.trimmingCharacters(in: CharacterSet(charactersIn: ".")))")
                    .accessibilityAddTraits(p == palette ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("palette-\(p.rawValue)")
                }
            } footer: {
                Text("A palette sets the background, text, accent and range shading. Low and high colours stay the same in every palette, so their meaning never changes. Light, dark or system is set under Appearance.")
            }
            .plateRows()
        }
        .plateList()
        .navigationTitle("Palette")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PaletteRow: View {
    let palette: PaletteID
    let selected: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let t = palette.tokens
        HStack(spacing: 12) {
            // Left half: light ground and accent. Right half: dark ground and accent.
            HStack(spacing: 0) {
                Theme.fixed(t.light.ground).overlay(Circle().fill(Theme.fixed(t.light.accent)).frame(width: 9, height: 9))
                Theme.fixed(t.dark.ground).overlay(Circle().fill(Theme.fixed(t.dark.accent)).frame(width: 9, height: 9))
            }
            .frame(width: 46, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.hair))
            VStack(alignment: .leading, spacing: 2) {
                Text(palette.name).foregroundStyle(theme.ink)
                Text(palette.note).font(.footnote).foregroundStyle(theme.ink2)
            }
            Spacer(minLength: 8)
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(theme.accent)
                .opacity(selected ? 1 : 0)
        }
        .contentShape(Rectangle())
        .frame(minHeight: 44)
    }
}

/// The same reading drawn in the palette's light and dark versions, whatever the current appearance.
private struct PaletteSpecimen: View {
    let palette: PaletteID
    let unit: GlucoseUnit

    var body: some View {
        let t = palette.tokens
        HStack(spacing: 10) {
            SpecimenPanel(tokens: t.light, mode: "Light", name: palette.name, unit: unit)
            SpecimenPanel(tokens: t.dark, mode: "Dark", name: palette.name, unit: unit)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(palette.name) palette, light and dark versions side by side")
    }
}

private struct SpecimenPanel: View {
    let tokens: TokenSet
    let mode: String
    let name: String
    let unit: GlucoseUnit

    var body: some View {
        let ground = Theme.fixed(tokens.ground)
        let ink = Theme.fixed(tokens.ink)
        let ink2 = Theme.fixed(tokens.ink2)
        let accent = Theme.fixed(tokens.accent)
        VStack(alignment: .leading, spacing: 8) {
            Text(mode.uppercased())
                .font(.caption2.weight(.semibold)).tracking(0.9)
                .foregroundStyle(ink2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // A specimen value for illustration, not a reading.
                Text(GlucoseValue(mmolL: 8.4).formatted(in: unit))
                    .font(.system(size: 40, weight: .thin))
                    .monospacedDigit()
                    .tracking(-1.6)
                    .foregroundStyle(ink)
                Text(unit.symbol).font(.caption2).foregroundStyle(ink2)
                Spacer(minLength: 0)
                ZStack {
                    Circle()
                        .trim(from: 0, to: (360 - 48) / 360)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(215 + 24))
                    Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(ink)
                }
                .frame(width: 28, height: 28)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] }
            }
            Rectangle().fill(Theme.fixed(tokens.hair)).frame(height: 1)
            ZStack(alignment: .bottom) {
                Theme.fixed(tokens.range).frame(height: 40)
                Theme.fixed(tokens.tight).frame(height: 26)
                SpecimenCurve().stroke(ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            .frame(height: 44)
            Text(name.uppercased())
                .font(.caption2.weight(.semibold)).tracking(0.9)
                .foregroundStyle(accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.fixed(tokens.hair)))
        .environment(\.colorScheme, mode == "Dark" ? .dark : .light)
    }
}

private struct SpecimenCurve: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: 0, y: h * 0.75))
        p.addCurve(to: CGPoint(x: w * 0.33, y: h * 0.45), control1: CGPoint(x: w * 0.12, y: h * 0.65), control2: CGPoint(x: w * 0.22, y: h * 0.35))
        p.addCurve(to: CGPoint(x: w * 0.66, y: h * 0.7), control1: CGPoint(x: w * 0.45, y: h * 0.6), control2: CGPoint(x: w * 0.55, y: h * 0.85))
        p.addCurve(to: CGPoint(x: w, y: h * 0.2), control1: CGPoint(x: w * 0.78, y: h * 0.55), control2: CGPoint(x: w * 0.9, y: h * 0.2))
        return p
    }
}
