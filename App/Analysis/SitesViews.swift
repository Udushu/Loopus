import AnalyticsCore
import Domain
import SwiftUI

/// Pod sites compared with each other (ADR 0012). A pattern with several possible causes: never "bad
/// site" or "bad pod", and no advice on when to change one.
struct SitesView: View {
    @State private var result: SitesResult?
    @State private var hasFailed = false
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()

    var body: some View {
        AnalysisScreen(title: "Sites", note: "The last \(AnalysisModel.siteDays) days. A site is the time from one pod or site change to the next. A new pod is also a new site, so Loopus cannot tell a poor site from a weak pod.") {
            if let result {
                content(result)
            } else if hasFailed {
                NoteView(kind: .error, systemImage: "exclamationmark.octagon", title: "Sites unavailable", detail: "Could not read the saved data.")
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Calculating…").foregroundStyle(theme.ink2)
                }
                .padding(.vertical, 24)
            }
        }
        .task { await load() }
    }

    private func load() async {
        // Coming back from one site does not calculate again.
        guard result == nil else { return }
        let loader = store.reportLoader
        let inRange = ranges.inRange
        let work = Task.detached(priority: .userInitiated) {
            try AnalysisModel.sites(loader: loader, inRange: inRange, timeZone: .current, now: Date())
        }
        let outcome = await withTaskCancellationHandler {
            await work.result
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        switch outcome {
        case .success(let r):
            result = r
            hasFailed = false
        case .failure:
            hasFailed = true
        }
    }

    @ViewBuilder
    private func content(_ r: SitesResult) -> some View {
        if r.report.sites.isEmpty {
            UnavailableNote(title: "No site changes", detail: "No \"Site Change\" was downloaded for this time. Insulin › Data check lists the event types that were uploaded.")
        } else {
            RuledStrip(cells: [
                StripCell(label: "Sites", value: "\(r.report.sites.count)"),
                StripCell(label: "Compared", value: "\(r.report.comparedCount)"),
                StripCell(label: "Possibly poor", value: r.report.comparedCount > 0 ? "\(r.report.possiblePoorCount)" : "—"),
            ])
            .accessibilityIdentifier("sitesStrip")
            Footnote("\"Possible poor site\" needs both signs: glucose ended clearly higher than Loop forecast, away from meals, and Loop used clearly more insulin than your settings give for the carbs. Clearly means outside the usual range of your other sites.")
            SectionTitle(title: "By day at the site", caption: "median")
            ValueTable(headers: r.report.wearDays.map { "Day \($0.day)" }, rows: SiteFormat.wearRows(r.report.wearDays, store.unit), columnWidth: 64)
                .accessibilityIdentifier("wearDays")
            Footnote("Compared sites only. A day needs \(SiteReport.minimumOtherSites) sites.")
            SectionTitle(title: "Each site", caption: "newest first")
            VStack(spacing: 0) {
                Hairline()
                ForEach(r.report.sites.reversed()) { site in
                    NavigationLink {
                        SiteDetailView(site: site, timeZone: r.timeZone)
                    } label: {
                        SiteRow(site: site, timeZone: r.timeZone)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(SiteFormat.isPossiblePoor(site) ? "possiblePoorSite" : "siteRow")
                    Hairline()
                }
            }
            Footnote(SiteFormat.otherCauses)
        }
    }
}

private struct SiteRow: View {
    let site: SiteWear
    let timeZone: TimeZone
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AnalysisFormat.dayTime(site.interval.start, timeZone)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.ink)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if SiteFormat.isPossiblePoor(site) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.high).accessibilityHidden(true)
                    }
                    Text("\(ReportFormat.duration(site.interval.duration)). \(SiteFormat.outcome(site.outcome))").foregroundStyle(theme.ink2)
                }
                .font(.footnote)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.ink2).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

struct SiteDetailView: View {
    let site: SiteWear
    let timeZone: TimeZone
    @Environment(LiveData.self) private var store

    private var note: String {
        let start = AnalysisFormat.dayTime(site.interval.start, timeZone), length = ReportFormat.duration(site.interval.duration)
        return site.isInUse ? "From \(start), \(length) so far." : "From \(start) to \(AnalysisFormat.dayTime(site.interval.end, timeZone)), \(length)."
    }

    var body: some View {
        AnalysisScreen(title: "Site", note: note) {
            if case .possiblePoor(let timing) = site.outcome {
                NoteView(kind: .warning, systemImage: "exclamationmark.triangle", title: "Insulin seemed to work less here",
                         detail: "Possible poor site. \(SiteFormat.timing(timing)) \(SiteFormat.otherCauses)")
            } else {
                Footnote(SiteFormat.explanation(site.outcome))
            }
            SectionTitle(title: "The two signs")
            ValueTable(headers: ["This site", "Usual", "Limit"], rows: signs, columnWidth: 72)
                .accessibilityIdentifier("siteSigns")
            Footnote(signsNote)
            if !site.days.isEmpty {
                SectionTitle(title: "Day by day")
                ValueTable(headers: ["Above forecast", "Insulin used"], rows: site.days.enumerated().map { day in
                    ValueTable.Row(name: "Day \(day.offset + 1)", values: [AnalysisFormat.signed(day.element.gapMgdL, store.unit), SiteFormat.percent(day.element.insulinPercent)])
                }, columnWidth: 90)
                Footnote("24 hours each, from the change. A last day under 20 hours is left out.")
            }
            SectionTitle(title: "Glucose and insulin", caption: "insulin partial")
            ValueTable(headers: ["This site"], rows: amounts, columnWidth: 110)
            SectionTitle(title: "What else happened")
            ValueTable(headers: ["This site"], rows: context, columnWidth: 110)
            Footnote("Insulin is as reported by Loop or estimated from the schedule.")
        }
    }

    private var signs: [ValueTable.Row] {
        let u = site.usual
        return [
            .init(name: "Above forecast", values: [AnalysisFormat.signed(site.measure.gapMgdL, store.unit), AnalysisFormat.signed(u?.gapMgdL, store.unit),
                                                   AnalysisFormat.signed(u?.gapLimitMgdL, store.unit)]),
            .init(name: "Insulin used", values: [SiteFormat.percent(site.measure.insulinPercent), SiteFormat.percent(u?.insulinPercent),
                                                 SiteFormat.percent(u?.insulinLimitPercent)]),
        ]
    }

    private var signsNote: String {
        let usual = site.usual.map { "Usual is the median of the \($0.siteCount) other compared sites. A value above the limit stands out." }
            ?? "There are not enough other sites to say what is usual."
        return "Above forecast: \(store.unit.symbol) above what Loop forecast an hour before, over \(site.measure.forecastCount) forecasts away from meals. Insulin used: percent of the scheduled basal plus the logged carbs at the uploaded carb ratio. \(usual)"
    }

    private var amounts: [ValueTable.Row] {
        func perDay(_ v: Double?) -> String { v.map { "\(InsulinFormat.units($0)) U" } ?? "—" }
        return [
            .init(name: "Mean glucose", values: [AnalysisFormat.glucose(site.glucose.mean?.mgdL, store.unit)]),
            .init(name: "In your range", values: [ReportFormat.percent(site.glucose.inRange?.percent)]),
            .init(name: "Coverage", values: [ReportFormat.percent(site.glucose.coveragePercent)]),
            .init(name: "Insulin per day", values: [perDay(site.insulinPerDay)]),
            .init(name: "Basal vs schedule, per day", values: [AnalysisFormat.signed(site.basalDifferencePerDay, decimals: 1, suffix: " U")]),
            .init(name: "Carbs logged per day", values: [site.carbGramsPerDay.map { "\(LiveFormat.grams($0.rounded())) g" } ?? "—"]),
        ]
    }

    private var context: [ValueTable.Row] {
        func time(_ t: TimeInterval) -> String { t > 0 ? ReportFormat.duration(t) : "none" }
        var rows: [ValueTable.Row] = [
            .init(name: "Settings changed", values: [site.context.settingsChanged ? "yes" : "no"]),
            .init(name: "Override on", values: [time(site.context.overrideTime)]),
            .init(name: "Pump suspended", values: [time(site.context.suspendedTime)]),
        ]
        for kind in LoggedEvent.Kind.allCases {
            if let n = site.context.events[kind] { rows.append(.init(name: "\(kind.title), logged", values: ["\(n)"])) }
        }
        return rows
    }
}

// MARK: - Formatting (display only)

enum SiteFormat {
    static let otherCauses = "Other possible causes: the pod itself, illness, carbs that were not logged, less activity, the sensor, or changed settings. With many sites, one can stand out by chance."

    static func percent(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0) } ?? "—" }

    static func isPossiblePoor(_ site: SiteWear) -> Bool {
        if case .possiblePoor = site.outcome { return true }
        return false
    }

    static func outcome(_ o: SiteWear.Outcome) -> String {
        switch o {
        case .possiblePoor(.fromStart): return "Possible poor site, from the start"
        case .possiblePoor(.gotWorse): return "Possible poor site, got worse"
        case .possiblePoor(.unclear): return "Possible poor site"
        case .onlyGlucoseHigher: return "Glucose above forecast, usual insulin"
        case .onlyMoreInsulin: return "More insulin, glucose as forecast"
        case .usual: return "As usual"
        case .notCompared(let reason): return "Not compared: \(self.reason(reason))"
        }
    }

    static func reason(_ r: SiteWear.NotCompared) -> String {
        switch r {
        case .inUse: return "still in use"
        case .short: return "under 24 hours"
        case .long: return "over 5 days, a change may be missing"
        case .fewForecasts: return "too few forecasts away from meals"
        case .insulinUnknown: return "insulin or carb ratio not fully known"
        case .fewSites: return "fewer than \(SiteReport.minimumOtherSites) other sites"
        }
    }

    static func timing(_ t: SiteWear.Timing) -> String {
        switch t {
        case .fromStart: return "It was so from the first day."
        case .gotWorse: return "The first day was usual, then it got worse."
        case .unclear: return "There is no clear pattern over the days."
        }
    }

    static func explanation(_ o: SiteWear.Outcome) -> String {
        switch o {
        case .possiblePoor(let t): return timing(t)
        case .onlyGlucoseHigher: return "Glucose ended higher than forecast, but Loop did not use more insulin than usual. One sign alone does not mark a site."
        case .onlyMoreInsulin: return "Loop used more insulin than usual, but glucose ended close to the forecast. One sign alone does not mark a site."
        case .usual: return "Both signs are within the usual range of your other sites."
        case .notCompared(let r): return "Not compared: \(reason(r))."
        }
    }

    static func wearRows(_ days: [SiteReport.WearDay], _ unit: GlucoseUnit) -> [ValueTable.Row] {
        [
            .init(name: "Above forecast, \(unit.symbol)", values: days.map { AnalysisFormat.signed($0.gapMgdL, unit) }),
            .init(name: "Insulin used", values: days.map { percent($0.insulinPercent) }),
            .init(name: "Sites", values: days.map { "\($0.siteCount)" }),
        ]
    }
}
