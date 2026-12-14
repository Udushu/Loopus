import DesignSystem
import Domain
import SwiftUI

struct SettingsView: View {
    @Environment(DemoStore.self) private var store
    @Environment(\.theme) private var theme
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system
    @AppStorage(SettingsKey.palette) private var palette = PaletteID.default
    private var ranges = StoredRanges()

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    Picker("Glucose unit", selection: $store.unit) {
                        ForEach(GlucoseUnit.allCases, id: \.self) { Text($0.symbol).tag($0) }
                    }
                    .accessibilityIdentifier("unitPicker")
                    LabeledContent("Time zone", value: TimeZone.current.identifier)
                    NavigationLink {
                        RangeEditorView(which: .inRange, unit: store.unit)
                    } label: {
                        LabeledContent("Your range", value: "\(ranges.inRange.label(in: store.unit)) \(store.unit.symbol)")
                    }
                    NavigationLink {
                        RangeEditorView(which: .tight, unit: store.unit)
                    } label: {
                        LabeledContent("Your tight range", value: "\(ranges.tightRange.label(in: store.unit)) \(store.unit.symbol)")
                    }
                    LabeledContent("Freshness labels", value: freshnessText)
                        .accessibilityHint("Display only, not an alarm. Not editable yet.")
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceSetting.allCases) { Text($0.title).tag($0) }
                    }
                    NavigationLink {
                        PaletteView()
                    } label: {
                        LabeledContent("Palette") {
                            HStack(spacing: 6) {
                                Circle().fill(theme.accent).frame(width: 10, height: 10).accessibilityHidden(true)
                                Text(palette.name)
                            }
                        }
                    }
                    .accessibilityIdentifier("paletteRow")
                } header: {
                    Text("Display")
                } footer: {
                    Text("Charts shade your range lightly and your tight range darker. Standard time in range in Reports stays 3.9–10.0.")
                }
                .plateRows()

                Section("Demo") {
                    Picker("Demo state", selection: $store.scenario) {
                        ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
                    }
                }
                .plateRows()

                Section("Nightscout") {
                    Text("Connection settings arrive in Phase 1. This build makes no network requests.")
                        .foregroundStyle(theme.ink2)
                }
                .plateRows()

                Section("Privacy and safety") {
                    Text("Read-only. Loopus never sends commands to Loop, changes pump settings or recommends doses. It is not a replacement for CGM or pump alarms.")
                    Text("No accounts, analytics or telemetry.")
                }
                .plateRows()

                Section("About") {
                    HStack(spacing: 12) {
                        BrandMark(size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Loopus").foregroundStyle(theme.ink)
                            Text("Version \(version) (\(build))")
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(theme.ink2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .plateRows()
            }
            .plateList()
            .navigationTitle("Settings")
        }
    }

    private var freshnessText: String {
        let p = store.freshnessPolicy
        return "\(Int(p.warningAfter / 60)) / \(Int(p.staleAfter / 60)) min"
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }
}

/// The app icon as provided, for first launch (112 pt) and Settings › About (30 pt) only.
struct BrandMark: View {
    let size: CGFloat

    var body: some View {
        Image("BrandMark")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
            .accessibilityHidden(true)
    }
}
