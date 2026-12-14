import AnalyticsCore
import Domain
import SwiftUI

/// Phase 0 Reports: time in the standard bands and coverage over the last 24 hours of demo data.
/// Your ranges, the statistics strip, the AGP and longer windows arrive in Phase 2.
struct ReportsView: View {
    @Environment(DemoStore.self) private var store
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let window: TimeInterval = 24 * 3600
                let samples = store.samples(lastHours: 24, now: context.date)
                let summary = SampleBandSummary(samples: samples)
                let coverage = SampleCoverage(observed: samples.count, window: window)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        DemoBadge()
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Time in bands")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(theme.ink)
                            if summary.total == 0 {
                                Text("Unavailable: no readings. Not shown as 0%.")
                                    .foregroundStyle(theme.ink2)
                                    .accessibilityIdentifier("bandsUnavailable")
                            } else {
                                BandBar(summary: summary)
                                VStack(spacing: 0) {
                                    ForEach(GlucoseBand.allCases.reversed(), id: \.self) { band in
                                        BandRow(band: band, fraction: summary.fraction(band),
                                                count: summary.counts[band] ?? 0, unit: store.unit)
                                        Hairline()
                                    }
                                }
                            }
                        }
                        Text("Last 24 hours, \(TimeZone.current.identifier). Standard bands, sample-weighted demo.")
                            .font(.footnote)
                            .foregroundStyle(theme.ink2)
                        RuledStrip(cells: coverageCells(coverage))
                        if coverage.isLowConfidence {
                            NoteView(kind: .warning, systemImage: "exclamationmark.triangle",
                                     title: "Low coverage",
                                     detail: "Fewer than 70% of the expected readings exist. Results are low confidence.")
                        }
                        Text("Phase 0 demo counts readings per band. Phase 2 replaces this with the duration-weighted metrics, mean, SD, CV, GMI and AGP defined in the specification.")
                            .font(.footnote)
                            .foregroundStyle(theme.ink2)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .groundBackground()
            }
            .navigationTitle("Reports")
        }
    }

    private func coverageCells(_ c: SampleCoverage) -> [StripCell] {
        [
            c.percent.map { StripCell(label: "Coverage", value: String(format: "%.0f", $0), unit: "%", note: "of expected") }
                ?? StripCell(label: "Coverage", value: "—", note: "unavailable", spoken: "unavailable"),
            StripCell(label: "Observed", value: "\(c.observed)", note: "readings", spoken: "\(c.observed) readings"),
            StripCell(label: "Missing", value: "\(c.missing)", note: "of \(c.expected) expected",
                      spoken: "\(c.missing) of \(c.expected) expected readings"),
        ]
    }
}

/// The pattern of a band: hatching for low and high (in opposite directions), an outline for in range.
/// Colour never carries the meaning alone.
struct BandFill: View {
    let band: GlucoseBand
    @Environment(\.theme) private var theme

    var body: some View {
        switch band {
        case .veryLow:
            theme.lowWash.overlay(Hatch(color: theme.low, spacing: 2.5, rising: true))
        case .low:
            theme.lowWash.overlay(Hatch(color: theme.low, spacing: 5, rising: true))
        case .inRange:
            theme.range.overlay(Rectangle().strokeBorder(theme.ink, lineWidth: 1))
        case .high:
            theme.highWash.overlay(Hatch(color: theme.high, spacing: 5, rising: false))
        case .veryHigh:
            theme.highWash.overlay(Hatch(color: theme.high, spacing: 2.5, rising: false))
        }
    }
}

/// One bar divided by band fraction, very low on the left to very high on the right.
private struct BandBar: View {
    let summary: SampleBandSummary

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(GlucoseBand.allCases, id: \.self) { band in
                    if let f = summary.fraction(band), f > 0 {
                        BandFill(band: band).frame(width: geo.size.width * f)
                    }
                }
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

private struct BandRow: View {
    let band: GlucoseBand
    let fraction: Double?
    let count: Int
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    var body: some View {
        let pct = fraction.map { String(format: "%.1f%%", $0 * 100) } ?? "Unavailable"
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            BandFill(band: band)
                .frame(width: 14, height: 14)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
            VStack(alignment: .leading, spacing: 1) {
                Text(band.title).font(.subheadline).foregroundStyle(theme.ink)
                Text("\(band.rangeLabel(in: unit)) \(unit.symbol)").font(.footnote).foregroundStyle(theme.ink2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(pct)
                    .font(.body.weight(band == .inRange ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                Text("\(count) readings").font(.footnote).monospacedDigit().foregroundStyle(theme.ink2)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(band.title), \(band.rangeLabel(in: unit)) \(unit.symbol)")
        .accessibilityValue("\(pct), \(count) readings")
    }
}
