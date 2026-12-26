import AnalyticsCore
import Domain
import SwiftUI

/// Searches the saved cycles of a range by structured criteria (`replay.search` v1, ADR 0017, PR 5). A result opens
/// cycle replay at its time. Facts the cache holds, oldest first: never ranked, never a clinical label.
struct ReplaySearchView: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @State private var model = ReplaySearchModel()
    @State private var days = ReplaySearchQuery.defaultDays
    @State private var criteria: Set<ReplaySearchCriterion> = [.failureReported, .uploadOnly, .cgmGapAtAnchor]
    @State private var horizon = ReplaySearchQuery.defaultHorizonMinutes
    @State private var threshold = ReplaySearchQuery.defaultThresholdMgdL

    private var scope: String { store.reportLoader.replay.scope }
    private var query: ReplaySearchQuery { ReplaySearchQuery(criteria: criteria, horizonMinutes: horizon, thresholdMgdL: threshold) }

    var body: some View {
        AnalysisScreen(title: "Search cycles") {
            Footnote("Finds saved cycles by what Loop uploaded and what was measured. A cycle is listed when it meets any chosen criterion. Notes and failure text are not searched, and nothing is ranked.")
            rangePicker
            criteriaList
            searchButton
            results
        }
        // Another range or site: the running search stops and nothing found for the old one is shown (spec §11.3).
        .onChange(of: days) { model.clear() }
        .onChange(of: criteria) { model.clear() }
        .onChange(of: horizon) { model.clear() }
        .onChange(of: threshold) { model.clear() }
        .onChange(of: scope) { model.clear() }
        .onChange(of: store.reportLoader.isSynthetic) { model.clear() }
        .onDisappear { model.cancel() }
    }

    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Days up to today").font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
            Picker("Days up to today", selection: $days) {
                ForEach(ReplaySearchModel.dayChoices, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("searchDays")
            Footnote("Never before the oldest saved Loop upload.")
        }
    }

    private var criteriaList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ReplaySearchCriterion.allCases, id: \.self) { c in
                Toggle(ReplaySearchFormat.title(c), isOn: Binding(
                    get: { criteria.contains(c) },
                    set: { on in if on { criteria.insert(c) } else { criteria.remove(c) } }
                ))
                .foregroundStyle(theme.ink)
                .accessibilityHint(ReplaySearchFormat.hint(c))
                .accessibilityIdentifier("searchCriterion-\(ReplaySearchFormat.key(c))")
                if c == .forecastError, criteria.contains(.forecastError) {
                    HStack {
                        Picker("At", selection: $horizon) {
                            ForEach(ReplayOutcomeEvaluation.horizonsMinutes, id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .accessibilityIdentifier("searchHorizon")
                        Picker("At least", selection: $threshold) {
                            ForEach(ReplaySearchModel.thresholdChoicesMgdL, id: \.self) { v in
                                Text(AnalysisFormat.glucose(v, store.unit) + " " + store.unit.symbol).tag(v)
                            }
                        }
                        .accessibilityIdentifier("searchThreshold")
                    }
                    .font(.footnote)
                    .padding(.leading, 12)
                }
            }
        }
    }

    private var searchButton: some View {
        HStack {
            if model.isSearching {
                Button("Stop") { model.cancel() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("searchStop")
                if let p = model.progress {
                    Text("\(p.done) of \(p.of) parts read").font(.footnote).foregroundStyle(theme.ink2)
                } else {
                    ProgressView()
                }
            } else {
                Button("Search") {
                    model.search(loader: store.reportLoader, days: days, query: query, timeZone: .current)
                }
                .buttonStyle(.borderedProminent)
                .disabled(criteria.isEmpty)
                .accessibilityIdentifier("searchRun")
            }
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var results: some View {
        if let failure = model.failure {
            Text(failure).font(.footnote).foregroundStyle(theme.ink)
        } else if let r = model.result, r.scope == scope, r.isSynthetic == store.reportLoader.isSynthetic {
            VStack(alignment: .leading, spacing: 0) {
                Text(summary(r)).font(.footnote).foregroundStyle(theme.ink2)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("searchSummary")
                ForEach(r.matches) { m in
                    Hairline()
                    NavigationLink { CycleReplayView(focus: m.anchorAt) } label: { row(m, r) }
                        .accessibilityIdentifier("searchResult")
                }
                if !r.matches.isEmpty { Hairline() }
            }
        }
    }

    private func row(_ m: ReplaySearchMatch, _ r: ReplaySearchFound) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AnalysisFormat.dayTime(m.anchorAt, r.timeZone) + (m.kind == .uploadOnly ? " (upload time)" : ""))
                    .foregroundStyle(theme.ink)
                Text(m.criteria.map { ReplaySearchFormat.found($0, m, unit: store.unit, horizon: r.query.horizonMinutes) }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(theme.ink2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(theme.ink2).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func summary(_ r: ReplaySearchFound) -> String {
        let shown = r.matches.count + r.notShown
        var parts = ["\(AnalysisFormat.count(shown, "cycle", "cycles")) found of \(r.cyclesSearched) searched, \(AnalysisFormat.day(r.range.start, r.timeZone)) to \(AnalysisFormat.day(r.range.end.addingTimeInterval(-1), r.timeZone))."]
        if r.notShown > 0 { parts.append("The first \(r.matches.count) are listed.") }
        if r.isTruncated { parts.append("Some saved uploads were not read, so cycles may be missing.") }
        if shown == 0 { parts.append("None of the chosen criteria were met.") }
        return parts.joined(separator: " ")
    }
}

enum ReplaySearchFormat {
    static func title(_ c: ReplaySearchCriterion) -> String {
        switch c {
        case .failureReported: "Failure reported"
        case .uploadOnly: "Upload without a cycle time"
        case .forecastError: "Forecast off by at least"
        case .pumpSuspended: "Pump reported suspended"
        case .repeatedUploads: "Uploaded more than once"
        case .cgmGapAtAnchor: "No reading in the 10 min before"
        }
    }

    static func hint(_ c: ReplaySearchCriterion) -> String {
        switch c {
        case .failureReported: "Cycles whose upload reports a failure reason. The text is not searched."
        case .uploadOnly: "Loop uploads that gave no cycle time"
        case .forecastError: "Cycles whose original forecast differs from the later measured value by at least the chosen amount"
        case .pumpSuspended: "Cycles whose upload reports the pump as suspended"
        case .repeatedUploads: "Cycles uploaded more than once with the same cycle time"
        case .cgmGapAtAnchor: "Cycles with no glucose reading in the 10 minutes up to the cycle"
        }
    }

    static func key(_ c: ReplaySearchCriterion) -> String {
        switch c {
        case .failureReported: "failure"
        case .uploadOnly: "uploadOnly"
        case .forecastError: "forecastError"
        case .pumpSuspended: "suspended"
        case .repeatedUploads: "repeated"
        case .cgmGapAtAnchor: "gap"
        }
    }

    /// What a result met, as a short fact.
    static func found(_ c: ReplaySearchCriterion, _ m: ReplaySearchMatch, unit: GlucoseUnit, horizon: Int) -> String {
        switch c {
        case .failureReported: "failure reported"
        case .uploadOnly: "no cycle time"
        case .forecastError: "forecast \(AnalysisFormat.signed(m.signedErrorMgdL, unit)) \(unit.symbol) at \(horizon) min"
        case .pumpSuspended: "pump suspended"
        case .repeatedUploads: "uploaded more than once"
        case .cgmGapAtAnchor: "no recent reading"
        }
    }
}
