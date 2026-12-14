import Domain
import SwiftUI

/// "Your range" and "your tight range" (ADR 0003), stored as mg/dL Doubles in UserDefaults.
/// Display settings only: Phase 0 uses them for chart shading. They are not alarms or Loop targets.
struct StoredRanges: DynamicProperty {
    @AppStorage(SettingsKey.inRangeLower) private var inLower = UserRange.defaultInRange.lower.mgdL
    @AppStorage(SettingsKey.inRangeUpper) private var inUpper = UserRange.defaultInRange.upper.mgdL
    @AppStorage(SettingsKey.tightLower) private var tightLower = UserRange.defaultTightRange.lower.mgdL
    @AppStorage(SettingsKey.tightUpper) private var tightUpper = UserRange.defaultTightRange.upper.mgdL

    /// Stored in range, or the default when the stored values are not a valid range.
    var inRange: UserRange {
        UserRange(lower: .init(mgdL: inLower), upper: .init(mgdL: inUpper)) ?? .defaultInRange
    }

    /// Stored tight range. Falls back to the default when invalid or not inside the in range.
    var tightRange: UserRange {
        let outer = inRange
        if let t = UserRange(lower: .init(mgdL: tightLower), upper: .init(mgdL: tightUpper)), t.isInside(outer) {
            return t
        }
        return UserRange.defaultTightRange.isInside(outer) ? .defaultTightRange : outer
    }

    /// Saves both ranges. Returns a message and saves nothing when the pair is not valid.
    @discardableResult
    nonmutating func save(inRange newIn: UserRange, tightRange newTight: UserRange) -> String? {
        guard newTight.isInside(newIn) else {
            return "Your tight range must sit inside your range. Nothing was saved."
        }
        inLower = newIn.lower.mgdL
        inUpper = newIn.upper.mgdL
        tightLower = newTight.lower.mgdL
        tightUpper = newTight.upper.mgdL
        return nil
    }
}

/// Edits one of the two ranges with steppers in the current unit. Invalid edits are not saved
/// and show an inline message (no alert).
struct RangeEditorView: View {
    enum Which { case inRange, tight }

    let which: Which
    let unit: GlucoseUnit

    private var ranges = StoredRanges()
    @State private var lower: Double = 0
    @State private var upper: Double = 0
    @State private var message: String?
    @State private var loaded = false
    @Environment(\.theme) private var theme

    init(which: Which, unit: GlucoseUnit) {
        self.which = which
        self.unit = unit
    }

    var body: some View {
        Form {
            Section {
                Stepper(value: $lower, in: bounds, step: step) {
                    LabeledContent("Lower limit", value: "\(format(lower)) \(unit.symbol)")
                }
                Stepper(value: $upper, in: bounds, step: step) {
                    LabeledContent("Upper limit", value: "\(format(upper)) \(unit.symbol)")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let message {
                        Label(message, systemImage: "exclamationmark.circle")
                            .foregroundStyle(theme.low)
                            .accessibilityIdentifier("rangeMessage")
                    }
                    Text(footer)
                }
            }
            .plateRows()

            Section {
                Button("Restore default \(defaultRange.label(in: unit)) \(unit.symbol)") {
                    lower = defaultRange.lower.value(in: unit)
                    upper = defaultRange.upper.value(in: unit)
                }
            }
            .plateRows()
        }
        .plateList()
        .navigationTitle(which == .inRange ? "Your range" : "Your tight range")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            let current = which == .inRange ? ranges.inRange : ranges.tightRange
            lower = current.lower.value(in: unit)
            upper = current.upper.value(in: unit)
            loaded = true
        }
        .onChange(of: lower) { commit() }
        .onChange(of: upper) { commit() }
    }

    private var defaultRange: UserRange {
        which == .inRange ? .defaultInRange : .defaultTightRange
    }

    private var footer: String {
        switch which {
        case .inRange:
            "Shaded lightly behind glucose charts. Standard time in range in Reports stays 3.9–10.0 mmol/L (70–180 mg/dL). Not an alarm or a Loop target."
        case .tight:
            "Shaded darker on top of your range. It must sit inside your range. Not an alarm or a Loop target."
        }
    }

    private var bounds: ClosedRange<Double> {
        let limits = UserRange.allowedLimits
        return GlucoseValue(mgdL: limits.lowerBound).value(in: unit)...GlucoseValue(mgdL: limits.upperBound).value(in: unit)
    }

    private var step: Double { unit == .mmolL ? 0.1 : 1 }

    private func format(_ v: Double) -> String {
        unit == .mmolL ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    private func value(_ v: Double) -> GlucoseValue {
        // Round to the display step so a saved limit shows exactly as it was set.
        unit == .mmolL ? GlucoseValue(mmolL: (v * 10).rounded() / 10) : GlucoseValue(mgdL: v.rounded())
    }

    private func commit() {
        guard loaded else { return }
        guard let edited = UserRange(lower: value(lower), upper: value(upper)) else {
            message = "The lower limit must be below the upper limit. Nothing was saved."
            return
        }
        switch which {
        case .inRange:
            message = ranges.save(inRange: edited, tightRange: ranges.tightRange)
        case .tight:
            message = ranges.save(inRange: ranges.inRange, tightRange: edited)
        }
    }
}
