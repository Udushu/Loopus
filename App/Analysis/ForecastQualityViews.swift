import AnalyticsCore
import Domain
import SwiftUI

// MARK: - Forecast

/// Loop's forecasts against what was measured (spec A02). The error is of the forecast as uploaded.
struct ForecastSection: View {
    let evaluation: ForecastEvaluation
    let result: AnalysisResult
    @Environment(LiveData.self) private var store

    private var unit: GlucoseUnit { store.unit }

    private func rows(_ errors: (ForecastEvaluation.Horizon) -> ForecastEvaluation.Errors?) -> [ValueTable.Row] {
        evaluation.horizons.map { h in
            let e = errors(h)
            return ValueTable.Row(name: "\(h.minutes) min", values: [
                AnalysisFormat.glucose(e?.maeMgdL, unit), AnalysisFormat.glucose(e?.rmseMgdL, unit),
                AnalysisFormat.signed(e?.biasMgdL, unit), "\(e?.count ?? 0)",
            ])
        }
    }

    private let headers = ["Mean error", "RMSE", "Bias", "Count"]

    private var lowCoverage: [ForecastEvaluation.Horizon] { evaluation.horizons.filter { $0.eligible > 0 && $0.isLowCoverage } }

    private var period: String {
        guard let first = evaluation.firstIssuedAt else { return "" }
        let n = evaluation.forecastCount
        return "\(AnalysisFormat.count(n, "forecast", "forecasts")) since \(AnalysisFormat.dayTime(first, result.timeZone))."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Loop's forecast", caption: "against readings")
            if evaluation.forecastCount == 0 {
                UnavailableNote(title: "No forecasts", detail: "No forecast was downloaded for this range. Nightscout may keep device status for a shorter time.")
            } else {
                Footnote(period)
                ValueTable(headers: headers, rows: rows { $0.all }, columnWidth: 66)
                    .accessibilityIdentifier("forecastTable")
                if !lowCoverage.isEmpty {
                    NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Low coverage",
                             detail: "Less than 70% of the forecasts have a reading to compare at \(lowCoverage.map { "\($0.minutes)" }.joined(separator: ", ")) min.")
                }
                SectionTitle(title: "No later entries")
                Footnote("Only forecasts after which no carbs and no manual bolus were logged before the compared time.")
                ValueTable(headers: headers, rows: rows { $0.undisturbed }, columnWidth: 66)
                Footnote("In \(unit.symbol). Bias is forecast minus measured: above zero, Loop expected more than was measured. Readings include the effect of everything that came after the forecast, so an error is not proof of wrong settings.")
            }
        }
    }
}

// MARK: - Quality

struct QualitySection: View {
    let report: DataQualityReport
    let result: AnalysisResult

    private func note(_ kind: QualityFlag.Kind) -> String {
        switch kind {
        case .gap: "No reading for more than 10 minutes."
        case .duplicate: "The same value uploaded twice."
        case .conflict: "Two values for one time. The first source record is used."
        case .future: "A wrong clock on a phone or uploader is possible."
        case .unchanged: "Possible sensor or upload problem."
        case .spike: "Possible sensor artefact."
        case .dropAndRebound: "Possible sensor artefact, for example pressure on the sensor."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Data quality", caption: "CGM readings")
            if report.readingCount == 0 && report.flags.isEmpty {
                UnavailableNote(title: "No readings", detail: "There are no glucose readings to check in this range.")
            } else {
                RuledStrip(cells: [
                    StripCell(label: "Readings", value: "\(report.readingCount)", note: "in this range"),
                    StripCell(label: "In gaps", value: ReportFormat.duration(report.gapTime), note: "over 10 min each"),
                ])
                VStack(spacing: 0) {
                    Hairline()
                    ForEach(QualityFlag.Kind.allCases, id: \.self) { kind in
                        row(kind)
                    }
                }
                Footnote("A flag is a pattern in the data, not a diagnosis. No reading is changed or left out of any report because of it.")
            }
        }
    }

    @ViewBuilder
    private func row(_ kind: QualityFlag.Kind) -> some View {
        let flags = report.flags.filter { $0.kind == kind }
        if flags.isEmpty {
            QualityEmptyRow(title: kind.title)
            Hairline()
        } else {
            DetailRow(title: kind.title, value: "\(flags.count)", id: "quality-\(kind.rawValue)") {
                QualityDetailView(title: kind.title, note: note(kind), flags: flags.reversed(), timeZone: result.timeZone)
            }
        }
    }
}

private struct QualityEmptyRow: View {
    let title: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text("none found")
        }
        .foregroundStyle(theme.ink2)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct QualityDetailView: View {
    let title: String
    let note: String
    let flags: [QualityFlag]
    let timeZone: TimeZone
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme

    private func detail(_ f: QualityFlag) -> String {
        var parts: [String] = []
        if f.duration >= 60 { parts.append("\(ReportFormat.duration(f.duration)), until \(AnalysisFormat.time(f.end, timeZone))") }
        if let low = f.lowestMgdL, let high = f.highestMgdL {
            let a = AnalysisFormat.glucose(low, store.unit), b = AnalysisFormat.glucose(high, store.unit)
            parts.append("\(a == b ? a : "\(a) to \(b)") \(store.unit.symbol)")
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        AnalysisScreen(title: title, note: "\(note) Newest first. Tap one to see the Loop cycle at that time.") {
            LazyVStack(alignment: .leading, spacing: 0) {
                Hairline()
                ForEach(flags) { f in
                    NavigationLink {
                        CycleReplayView(focus: f.start)
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AnalysisFormat.dayTime(f.start, timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                                Text(detail(f)).font(.footnote).foregroundStyle(theme.ink2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2)
                                .accessibilityHidden(true)
                        }
                        .monospacedDigit()
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens cycle replay at this time")
                    .accessibilityIdentifier("qualityFlag")
                    Hairline()
                }
            }
        }
    }
}
