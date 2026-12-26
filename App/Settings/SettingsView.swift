import DesignSystem
import Domain
import SwiftUI

struct SettingsView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system
    @AppStorage(SettingsKey.palette) private var palette = PaletteID.default
    @AppStorage(SettingsKey.chartColours) private var chartColours = ChartColours.colour
    @AppStorage(SettingsKey.conciseChart) private var conciseChart = false
    @AppStorage(SettingsKey.chartScale) private var chartScale = ChartScale.automatic
    @AppStorage(SettingsKey.chartTime) private var chartTime = ChartTimeAxis.clock
    @AppStorage(SettingsKey.readingDots) private var readingDots = true
    @AppStorage(SettingsKey.highLowValues) private var highLowValues = true
    @AppStorage(SettingsKey.insulinType) private var insulinType = InsulinType.default
    private var ranges = StoredRanges()
    @State private var confirmDisconnect = false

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
                    Picker("Chart colours", selection: $chartColours) {
                        ForEach(ChartColours.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("chartColoursPicker")
                } header: {
                    Text("Display")
                } footer: {
                    Text("Charts shade your range lightly and your tight range darker. Your range also sets the high and low status on Live. Standard time in range in Reports stays 3.9–10.0. Chart colours: glucose lines are amber above your range and red below it, and compared days each have a colour. Monochrome draws these lines in one colour.")
                }
                .plateRows()

                Section {
                    Picker("Glucose scale", selection: $chartScale) {
                        ForEach(ChartScale.allCases, id: \.self) { scale in
                            Text(scale.limits.map { "\($0.label(in: store.unit)) \(store.unit.symbol)" } ?? "Auto").tag(scale)
                        }
                    }
                    .accessibilityIdentifier("chartScalePicker")
                    Picker("Time axis", selection: $chartTime) {
                        Text("Clock time").tag(ChartTimeAxis.clock)
                        Text("Relative").tag(ChartTimeAxis.relative)
                    }
                    .accessibilityIdentifier("chartTimePicker")
                    Toggle("Reading dots", isOn: $readingDots)
                        .accessibilityIdentifier("readingDotsToggle")
                    Toggle("High and low values", isOn: $highLowValues)
                        .accessibilityIdentifier("highLowValuesToggle")
                    Toggle("Concise chart", isOn: $conciseChart)
                        .accessibilityIdentifier("conciseChartToggle")
                } header: {
                    Text("Live chart")
                } footer: {
                    Text("Auto fits the scale to the readings. The two fixed scales stretch only when a reading or the forecast goes past them, so nothing is cut off. Relative time counts hours from the current reading: minus is the past, plus is the forecast. Reading dots show in the 3 h view only; in longer views they would run together. High and low values mark the highest and lowest reading in view. Concise chart hides the legend and the No data labels; missing time stays hatched, and VoiceOver still reads it.")
                }
                .plateRows()

                Section {
                    Picker("Refresh every", selection: $store.pollingInterval) {
                        ForEach(PollingInterval.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("pollingPicker")
                    Stepper(value: warningMinutes, in: FreshnessPolicy.minuteRange.lowerBound...(FreshnessPolicy.minuteRange.upperBound - 1)) {
                        LabeledContent("Getting old after", value: "\(store.freshnessPolicy.warningMinutes) min")
                    }
                    .accessibilityIdentifier("warningStepper")
                    Stepper(value: staleMinutes, in: (store.freshnessPolicy.warningMinutes + 1)...FreshnessPolicy.minuteRange.upperBound) {
                        LabeledContent("Stale after", value: "\(store.freshnessPolicy.staleMinutes) min")
                    }
                    .accessibilityIdentifier("staleStepper")
                } header: {
                    Text("Refresh and freshness")
                } footer: {
                    Text("Loopus refreshes at this interval while it is open. When it is closed, iOS may let it refresh now and then, at times iOS chooses, so it opens with newer data. To turn that off, use iOS Settings › General › Background App Refresh. It is not glucose monitoring. Freshness labels only change how a reading's age is described. They are not alarms.")
                }
                .plateRows()

                Section {
                    Picker("Insulin type", selection: $insulinType) {
                        ForEach(InsulinType.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("insulinTypePicker")
                } header: {
                    Text("Insulin")
                } footer: {
                    Text("Choose the insulin in your pump. Loopus uses it only to estimate insulin on board in Analysis. It changes nothing in Loop.")
                }
                .plateRows()

                if store.isDemo {
                    Section("Demo") {
                        Picker("Demo state", selection: $store.scenario) {
                            ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    .plateRows()
                }

                nightscoutSection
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

    @ViewBuilder
    private var nightscoutSection: some View {
        let ns = store.nightscout
        Section {
            if let url = ns.siteURL {
                LabeledContent("Site", value: url.host ?? "connected")
                LabeledContent("Token", value: "Saved in Keychain")
                LabeledContent("Last successful sync", value: ns.lastSuccessfulSync.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "not yet")
                if let error = ns.lastError {
                    Text(error).foregroundStyle(theme.ink2)
                }
                Button(ns.isSyncing ? "Syncing…" : "Sync now") { Task { await store.refresh() } }
                    .disabled(ns.isSyncing)
                Button("Disconnect and delete local data", role: .destructive) { confirmDisconnect = true }
                    .confirmationDialog("Disconnect Nightscout?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                        Button("Disconnect and delete", role: .destructive) {
                            store.journal.deleteSaved()
                            ns.disconnect()
                        }
                    } message: {
                        Text("This deletes the token from the Keychain, all data cached from this site on this iPhone and your notes on its cycles. Nothing on Nightscout changes.")
                    }
            } else {
                NavigationLink {
                    ConnectionForm()
                } label: {
                    Text("Connect Nightscout")
                }
                .accessibilityIdentifier("connectRow")
            }
        } header: {
            Text("Nightscout")
        } footer: {
            Text(ns.isConnected ? "Read-only. Data is cached on this iPhone and excluded from backups." : "Not connected. Live and Reports show synthetic demo data.")
        }
    }

    private var warningMinutes: Binding<Int> {
        Binding {
            store.freshnessPolicy.warningMinutes
        } set: { w in
            let stale = max(store.freshnessPolicy.staleMinutes, w + 1)
            if let p = FreshnessPolicy(warningMinutes: w, staleMinutes: stale) { store.freshnessPolicy = p }
        }
    }

    private var staleMinutes: Binding<Int> {
        Binding {
            store.freshnessPolicy.staleMinutes
        } set: { s in
            if let p = FreshnessPolicy(warningMinutes: store.freshnessPolicy.warningMinutes, staleMinutes: s) {
                store.freshnessPolicy = p
            }
        }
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
