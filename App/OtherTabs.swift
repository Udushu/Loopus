import AnalyticsCore
import Domain
import SwiftUI

struct ReportsView: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let window: TimeInterval = 24 * 3600
                let samples = store.samples(lastHours: 24, now: context.date)
                let summary = SampleBandSummary(samples: samples)
                let coverage = SampleCoverage(observed: samples.count, window: window)
                List {
                    Section { DemoBadge() }
                    Section {
                        LabeledContent("Window", value: "Last 24 hours, \(TimeZone.current.identifier)")
                        LabeledContent("Coverage", value: coverage.percent.map { String(format: "%.0f%% (%ld of %ld readings)", $0, coverage.observed, coverage.expected) } ?? "Unavailable")
                        if coverage.isLowConfidence {
                            Label("Low coverage: results are low confidence.", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                        }
                    } header: {
                        Text("Data window")
                    }
                    Section {
                        if summary.total == 0 {
                            Text("Unavailable: no readings. Not shown as 0%.")
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("bandsUnavailable")
                        } else {
                            ForEach(GlucoseBand.allCases.reversed(), id: \.self) { band in
                                BandRow(band: band, fraction: summary.fraction(band), unit: store.unit)
                            }
                        }
                    } header: {
                        Text("Time in bands (demo, sample-weighted)")
                    } footer: {
                        Text("Phase 0 demo counts readings per band. Phase 2 replaces this with the duration-weighted metrics, mean, SD, CV, GMI and AGP defined in the specification.")
                    }
                }
            }
            .navigationTitle("Reports")
        }
    }
}

private struct BandRow: View {
    @Environment(\.theme) private var theme
    let band: GlucoseBand
    let fraction: Double?
    let unit: GlucoseUnit

    var body: some View {
        let pct = fraction.map { $0 * 100 }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(band.title).font(.body.weight(.semibold))
                Text("\(band.rangeLabel(in: unit)) \(unit.symbol)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(pct.map { String(format: "%.1f%%", $0) } ?? "Unavailable").monospacedDigit()
            }
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat((pct ?? 0) / 100))
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch band {
        case .veryLow, .low: theme.low
        case .inRange: theme.ink
        case .high, .veryHigh: theme.high
        }
    }
}

struct InsulinView: View {
    var body: some View {
        NavigationStack {
            List {
                Section { DemoBadge() }
                Section {
                    ContentUnavailableView {
                        Label("Insulin reporting arrives in Phase 3", systemImage: "drop")
                    } description: {
                        Text("Total daily insulin, basal and bolus splits, and coverage will only be shown after the real Nightscout schema has been mapped. Confirmed, estimated and unknown insulin will be kept separate. No dose recommendations.")
                    }
                }
            }
            .navigationTitle("Insulin")
        }
    }
}

struct AnalysisView: View {
    var body: some View {
        NavigationStack {
            List {
                Section { DemoBadge() }
                Section {
                    ContentUnavailableView {
                        Label("Analysis arrives in Phase 4", systemImage: "magnifyingglass")
                    } description: {
                        Text("Time windows, meal episodes, overnight patterns and forecast error. Descriptive only, with coverage and confounders shown.")
                    }
                }
            }
            .navigationTitle("Analysis")
        }
    }
}
