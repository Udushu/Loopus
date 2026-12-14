import AnalyticsCore
import Charts
import Domain
import SwiftUI

struct LiveView: View {
    @Environment(LiveData.self) private var store
    @State private var hours = 6

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let now = context.date
                let freshness = store.freshnessPolicy.classify(sourceTimestamp: store.latest?.measuredAt, now: now)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if store.isDemo { DemoRow() }
                        LiveNotes(freshness: freshness, now: now)
                        CurrentGlucoseHeader(freshness: freshness, now: now)
                        GlucoseChart(hours: hours, now: now)
                        Picker("Chart window", selection: $hours) {
                            ForEach([3, 6, 12, 24], id: \.self) { Text("\($0) h").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LoopStrips(now: now)
                        TreatmentsRow(now: now)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                // Pull to refresh is the only manual refresh (ADR 0006). VoiceOver also gets a named
                // "Refresh" action on the current-glucose header.
                .refreshable { await store.refresh() }
                .groundBackground()
            }
            // No title bar: Live is the expected state, so the screen says nothing about it. Only a
            // problem (offline, failed refresh, stale reading) gets a note, at the top (ADR 0006).
            // The title stays for the back button and VoiceOver.
            .navigationTitle("Live")
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// Demo marker and the demo state menu, in the content because Live has no title bar.
private struct DemoRow: View {
    @Environment(LiveData.self) private var store

    var body: some View {
        HStack {
            DemoBadge()
            Spacer(minLength: 8)
            Menu {
                Picker("Demo state", selection: Bindable(store).scenario) {
                    ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label("Demo state", systemImage: "testtube.2")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityIdentifier("demoStateMenu")
        }
    }
}

// MARK: - Notes

/// Offline and stale notes. Shown only in those states.
private struct LiveNotes: View {
    @Environment(LiveData.self) private var store
    let freshness: Freshness
    let now: Date

    var body: some View {
        if store.isOffline {
            NoteView(kind: .warning, systemImage: "wifi.slash",
                     title: "Offline, showing saved data",
                     detail: store.connectionDescription)
        } else if let error = store.refreshError {
            NoteView(kind: .warning, systemImage: "arrow.clockwise.circle",
                     title: "Last refresh failed, showing saved data",
                     detail: "\(error) Loopus tries again while it is open.")
        }
        if freshness == .stale, let latest = store.latest {
            NoteView(kind: .warning, systemImage: "clock.badge.exclamationmark",
                     title: "Newest reading is \(minutes(since: latest.measuredAt, now: now)) min old",
                     detail: "Measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened)). The time since then is missing, not filled in. Loopus is not an alarm.")
        }
    }
}

// MARK: - Header

private struct CurrentGlucoseHeader: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()
    let freshness: Freshness
    let now: Date

    init(freshness: Freshness, now: Date) {
        self.freshness = freshness
        self.now = now
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let latest = store.latest {
                let stale = freshness == .stale
                let age = minutes(since: latest.measuredAt, now: now)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Numeral(value: latest.glucose.formatted(in: store.unit), unit: store.unit.symbol, struck: stale)
                        Spacer(minLength: 0)
                        FreshnessRing(freshness: freshness, trend: latest.trend, ageMinutes: age)
                            .padding(.top, 8)
                    }
                    // No high or low status on a stale reading, in the same way as the trend words.
                    if !stale {
                        RangeStatusLine(status: rangeStatus(latest), range: ranges.inRange, unit: store.unit)
                            .padding(.top, 6)
                    }
                    trendLine(latest: latest, stale: stale, age: age)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenHeader(latest: latest, stale: stale, age: age))
                .accessibilityAction(named: "Refresh") {
                    Task { await store.refresh() }
                }
                .accessibilityIdentifier("currentGlucose")
            } else {
                Text("No glucose data")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(theme.ink)
                    .accessibilityIdentifier("currentGlucose")
                Text("Nothing has been received. Missing data is never shown as zero.")
                    .font(.subheadline)
                    .foregroundStyle(theme.ink2)
            }
            FreshnessLabel(freshness: freshness, policy: store.freshnessPolicy, syncedAt: store.lastSuccessfulSync)
        }
    }

    @ViewBuilder
    private func trendLine(latest: GlucoseSample, stale: Bool, age: Int) -> some View {
        let ageText = age == 0 ? "less than 1 min ago" : "\(age) min ago"
        if stale {
            // No trend words on a stale reading (older than the stale threshold).
            Text("Measured \(latest.measuredAt.formatted(date: .omitted, time: .shortened)) · \(ageText)")
                .font(.body)
                .foregroundStyle(theme.ink2)
        } else {
            let slope = store.measuredSlope.map { " \(slopeText($0)) per 5 min ·" } ?? ""
            Text("\(Text(latest.trend.spokenDescription).fontWeight(.semibold).foregroundStyle(theme.ink))\(Text("\(slope) \(ageText)").foregroundStyle(theme.ink2))")
                .font(.body)
        }
    }

    private func spokenHeader(latest: GlucoseSample, stale: Bool, age: Int) -> String {
        var parts = ["Glucose \(latest.glucose.formatted(in: store.unit)) \(store.unit.symbol)"]
        if !stale {
            parts.append(rangeStatus(latest).spoken(range: ranges.inRange, unit: store.unit))
            parts.append(latest.trend.spokenDescription)
            if let s = store.measuredSlope { parts.append("\(slopeText(s)) \(store.unit.symbol) per 5 minutes") }
        }
        parts.append(age == 0 ? "less than 1 minute ago" : "\(age) minutes ago")
        return parts.joined(separator: ", ")
    }

    private func rangeStatus(_ latest: GlucoseSample) -> RangeStatus {
        RangeStatus.classify(latest.glucose, range: ranges.inRange, unit: store.unit)
    }

    private func slopeText(_ mgdLPerMinute: Double) -> String {
        let per5 = GlucoseValue(mgdL: abs(mgdLPerMinute) * 5)
        let sign = mgdLPerMinute < 0 ? "−" : "+"
        return "\(sign)\(per5.formatted(in: store.unit))"
    }
}

/// The one thin numeral per screen. Wraps the unit below instead of truncating at large text sizes.
private struct Numeral: View {
    let value: String
    let unit: String
    let struck: Bool
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 96

    var body: some View {
        let s = min(size, 150)
        let number = Text(value)
            .font(.system(size: s, weight: .thin))
            .monospacedDigit()
            .tracking(-0.045 * s)
            .foregroundStyle(theme.ink)
            .strikethrough(struck, color: theme.ink2)
        let unitText = Text(unit).font(.title3).foregroundStyle(theme.ink2)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                number.fixedSize()
                unitText.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                number.fixedSize()
                unitText
            }
        }
    }
}

/// Where the reading sits against your range (ADR 0006). Words and an icon carry the meaning; the
/// low or high colour only supports them. Very low and very high add a wash behind the words, never
/// motion. In range is a quiet grey line, so the header keeps its height. Display only, not an alarm.
private struct RangeStatusLine: View {
    let status: RangeStatus
    let range: UserRange
    let unit: GlucoseUnit
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            Text(status.title(range: range, unit: unit))
        } icon: {
            if let icon {
                Image(systemName: icon)
            }
        }
        .labelStyle(RangeStatusLabelStyle(showsIcon: icon != nil))
        .font(.subheadline.weight(status == .inRange ? .medium : .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, status.isVery ? 8 : 0)
        .padding(.vertical, status.isVery ? 3 : 0)
        .background {
            if status.isVery {
                RoundedRectangle(cornerRadius: 4).fill(status.isLow ? theme.lowWash : theme.highWash)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var icon: String? {
        if status.isHigh { return "arrow.up.to.line" }
        if status.isLow { return "arrow.down.to.line" }
        return nil
    }

    private var color: Color {
        if status.isHigh { return theme.high }
        if status.isLow { return theme.low }
        return theme.ink2
    }
}

private struct RangeStatusLabelStyle: LabelStyle {
    let showsIcon: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if showsIcon { configuration.icon }
            configuration.title
        }
    }
}

/// Freshness shown with icon and words, never colour alone. Display only, not an alarm.
struct FreshnessLabel: View {
    let freshness: Freshness
    let policy: FreshnessPolicy
    /// Last successful sync. Nil in demo mode, which never pretends to sync.
    var syncedAt: Date? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            Text(text).foregroundStyle(theme.ink2)
        } icon: {
            Image(systemName: icon).foregroundStyle(iconColor)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("freshness")
    }

    /// Status, then the sync time when there is one, then the disclaimer. Words, never colour alone.
    private var text: String {
        let synced = syncedAt.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" }
        let disclaimer = "Display only, not an alarm"
        switch freshness {
        case .stale:
            // Sentence form: the instruction is a full stop, not one more item in a list.
            let middle = synced.map { "\($0). " } ?? ""
            return "\(status). \(middle)\(disclaimer)"
        default:
            return ([status] + (synced.map { [$0] } ?? []) + [disclaimer]).joined(separator: " · ")
        }
    }

    private var status: String {
        switch freshness {
        case .current: "Current"
        case .warning: "Getting old: \(policy.warningMinutes) min or more"
        case .stale: "Older than \(policy.staleMinutes) min — check the Dexcom app"
        case .noData: "No data"
        }
    }

    private var icon: String {
        switch freshness {
        case .current: "checkmark.circle"
        case .warning: "clock"
        case .stale: "exclamationmark.triangle"
        case .noData: "questionmark.circle"
        }
    }

    private var iconColor: Color {
        switch freshness {
        case .current: theme.accent
        case .warning, .stale: theme.high
        case .noData: theme.ink2
        }
    }
}

// MARK: - Freshness ring

/// The open ring from the logo. The gap is centred at the upper left and widens as the reading ages.
/// Decorative: the header's spoken label already gives the trend and age.
struct FreshnessRing: View {
    let freshness: Freshness
    let trend: GlucoseTrend
    let ageMinutes: Int
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .title) private var scaled: CGFloat = 68

    var body: some View {
        let side = min(max(scaled, 68), 68 * 1.3)
        let k = side / 68
        let style = ringStyle
        ZStack {
            Circle()
                .trim(from: 0, to: (360 - style.gap) / 360)
                .stroke(theme.accent, style: StrokeStyle(lineWidth: style.lineWidth * k,
                                                         lineCap: style.dashed ? .butt : .round,
                                                         dash: style.dashed ? [3 * k, 4 * k] : []))
                // Angles run clockwise from 3 o'clock; the gap is centred at 215° (about 10 o'clock).
                .rotationEffect(.degrees(215 + style.gap / 2))
                .padding(5 * k)
            if freshness == .stale {
                Text("\(ageMinutes)m")
                    .font(.system(size: 15 * k, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
            } else {
                TrendArrow(trend: trend, size: 22 * k)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private var ringStyle: (gap: Double, lineWidth: CGFloat, dashed: Bool) {
        switch freshness {
        case .current, .noData: (48, 3.5, false)
        case .warning: (95, 3.5, false)
        case .stale: (150, 2, true)
        }
    }
}

private struct TrendArrow: View {
    let trend: GlucoseTrend
    let size: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            switch trend {
            case .unknown:
                Image(systemName: "questionmark")
            case .doubleUp, .doubleDown:
                HStack(spacing: -size * 0.35) {
                    Image(systemName: "arrow.right")
                    Image(systemName: "arrow.right")
                }
                .rotationEffect(.degrees(angle))
            default:
                Image(systemName: "arrow.right").rotationEffect(.degrees(angle))
            }
        }
        .font(.system(size: size, weight: .regular))
        .foregroundStyle(theme.ink)
    }

    private var angle: Double {
        switch trend {
        case .doubleUp, .singleUp: -90
        case .fortyFiveUp: -45
        case .flat, .unknown: 0
        case .fortyFiveDown: 45
        case .singleDown, .doubleDown: 90
        }
    }
}

// MARK: - Plate chart

private struct GlucoseChart: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    private var ranges = StoredRanges()
    /// Concise chart (Settings › Display, ADR 0006): hides the legend and the "No data" labels.
    /// The gap hatching and the chart summary for VoiceOver stay.
    @AppStorage(SettingsKey.conciseChart) private var conciseSetting = false
    private var concise: Bool { conciseSetting || LaunchOptions.conciseChart }
    /// The plot's horizontal frame, reported by the overlay, so the lanes below share its time axis.
    @State private var plotX: PlotX?
    /// The tapped marker, shown in one detail line under the lanes.
    @State private var selection: ChartSelection?
    let hours: Int
    let now: Date

    /// Height of the lane above the plot that holds the forecast and latest labels.
    private let labelLane: CGFloat = 40
    private let plotHeight: CGFloat = 120

    init(hours: Int, now: Date) {
        self.hours = hours
        self.now = now
    }

    var body: some View {
        let unit = store.unit
        let samples = store.samples(lastHours: hours, now: now)
        let segments = Timeline.continuousSegments(samples)
        // The forecast gets at most a third of the plot width: half the window past now (ADR 0006).
        // Loop's full forecast stays in Eventual below.
        let fullForecast = store.forecast
        let forecastLimit = now.addingTimeInterval(Double(hours) * 3600 / 2)
        let forecast = fullForecast.filter { $0.date <= forecastLimit }
        let forecastCut = forecast.count < fullForecast.count
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let end = max(now, forecast.last?.date ?? now)
        let inRange = ranges.inRange
        let tight = ranges.tightRange
        let gaps = ChartGap.find(segments: segments, latest: samples.last, hasForecast: !forecast.isEmpty, now: now)
        let yDomain = makeYDomain(samples: samples, forecast: forecast, inRange: inRange, unit: unit)
        let yTicks = [inRange.lower, tight.upper, inRange.upper, GlucoseValue(mgdL: 250)]
            .map { $0.value(in: unit) }
            .filter { yDomain.contains($0) }
        let boluses = store.treatments.boluses(from: start, to: now.addingTimeInterval(60))
        let carbs = store.treatments.carbs(from: start, to: now.addingTimeInterval(60))
        let hasTreatments = !boluses.isEmpty || !carbs.isEmpty
        let treatments = store.treatments
        let tempSteps = BasalTimeline.tempSteps(treatments, from: start, to: now)
        let scheduledSteps = BasalTimeline.scheduledSteps(store.profile, from: start, to: now)
        let suspensions = BasalTimeline.suspensions(treatments).filter { ($0.end ?? now) > start && $0.start < now }
        let hasBasal = !tempSteps.isEmpty || !scheduledSteps.isEmpty || !suspensions.isEmpty
        // Treatment markers sit right under the plot, between it and the hour labels.
        let treatmentGap: CGFloat = hasTreatments ? TreatmentLane.height + 4 : 0
        let lanesBelow = hasBasal ? BasalLane.height : 0

        VStack(alignment: .leading, spacing: 8) {
            if samples.isEmpty {
                ContentUnavailableView {
                    Label("No readings in this range", systemImage: "chart.line.downtrend.xyaxis")
                        .foregroundStyle(theme.ink)
                } description: {
                    Text("Gaps are shown as missing, not as zero.").foregroundStyle(theme.ink2)
                }
                .frame(height: 220)
            } else {
                // The label lanes are separate views, not padding on the chart: padding shifted the
                // overlay's drawing against the plot frame by the padding height.
                VStack(spacing: 0) {
                    Color.clear.frame(height: labelLane)
                    Chart {
                        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                      yStart: .value("Range low", inRange.lower.value(in: unit)),
                                      yEnd: .value("Range high", inRange.upper.value(in: unit)))
                            .foregroundStyle(theme.range)
                        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                      yStart: .value("Tight low", tight.lower.value(in: unit)),
                                      yEnd: .value("Tight high", tight.upper.value(in: unit)))
                            .foregroundStyle(theme.tight)
                        // One series per continuous segment, so a gap is never bridged.
                        ForEach(segments) { segment in
                            ForEach(segment.samples) { s in
                                LineMark(x: .value("Time", s.measuredAt),
                                         y: .value("Glucose", s.glucose.value(in: unit)),
                                         series: .value("Series", "Observed \(segment.id)"))
                                    .foregroundStyle(theme.ink)
                                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            }
                        }
                        ForEach(forecast) { p in
                            LineMark(x: .value("Time", p.date),
                                     y: .value("Glucose", p.glucose.value(in: unit)),
                                     series: .value("Series", "Loop forecast"))
                                .foregroundStyle(theme.ink)
                                .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [3, 3]))
                        }
                        if let latest = samples.last {
                            PointMark(x: .value("Time", latest.measuredAt), y: .value("Glucose", latest.glucose.value(in: unit)))
                                .symbolSize(110)
                                .foregroundStyle(theme.ground)
                            PointMark(x: .value("Time", latest.measuredAt), y: .value("Glucose", latest.glucose.value(in: unit)))
                                .symbolSize(40)
                                .foregroundStyle(theme.ink)
                        }
                    }
                    .chartXScale(domain: start...end)
                    .chartYScale(domain: yDomain)
                    .chartXAxis {
                        // `.aligned` keeps the first and last labels inside the plot instead of clipping them.
                        AxisMarks(preset: .aligned, values: .stride(by: .hour, count: hours >= 24 ? 4 : hours >= 12 ? 2 : 1)) { _ in
                            AxisTick().foregroundStyle(theme.hair)
                            AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)),
                                           verticalSpacing: hasTreatments ? treatmentGap : nil)
                                .foregroundStyle(theme.ink2)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: yTicks) { value in
                            AxisGridLine().foregroundStyle(theme.hair)
                            AxisValueLabel {
                                Text(axisLabel(value.as(Double.self), unit: unit))
                            }
                            .foregroundStyle(theme.ink2)
                        }
                    }
                    .chartOverlay { proxy in
                        ChartAnnotations(proxy: proxy, unit: unit, gaps: gaps,
                                         latest: samples.last, forecastEnd: forecast.last, forecastCut: forecastCut,
                                         labelLane: labelLane,
                                         showsGapLabels: !concise, lanesBelow: lanesBelow)
                    }
                    .frame(height: plotHeight + 24 + treatmentGap)
                    .accessibilityElement()
                    .accessibilityLabel("Glucose chart, last \(hours) hours")
                    .accessibilityValue(summary(samples: samples, gaps: gaps.count, inRange: inRange, tight: tight, unit: unit))
                    .accessibilityIdentifier("glucoseChart")
                    // Treatment markers on the plot's time axis, directly under the plot (ADR 0006).
                    .overlay(alignment: .topLeading) {
                        if hasTreatments, let plotX {
                            TreatmentLane(boluses: boluses, carbs: carbs, start: start, end: end,
                                          plot: plotX, selection: $selection)
                                .offset(y: plotX.maxY + 2)
                        }
                    }
                    // Basal panel on the plot's time axis (ADR 0006).
                    if hasBasal {
                        Color.clear
                            .frame(height: BasalLane.height)
                            .overlay {
                                if let plotX {
                                    BasalLane(temps: tempSteps, scheduled: scheduledSteps, suspensions: suspensions,
                                              start: start, end: end, now: now, plot: plotX, selection: $selection)
                                }
                            }
                    }
                    // Lane for gap labels.
                    Color.clear.frame(height: gaps.isEmpty || concise ? 0 : 22)
                }
                .onPreferenceChange(PlotXKey.self) { value in plotX = value }

                if let selection {
                    ChartSelectionDetail(selection: selection) { self.selection = nil }
                }

                if !concise {
                    ChartLegend(hasForecast: !forecast.isEmpty, hasGaps: !gaps.isEmpty, hasTreatments: hasTreatments,
                                rangeLabel: inRange.label(in: unit), tightLabel: tight.label(in: unit))
                }
            }
        }
        .onChange(of: hours) { selection = nil }
    }

    private func makeYDomain(samples: [GlucoseSample], forecast: [ForecastPoint], inRange: UserRange, unit: GlucoseUnit) -> ClosedRange<Double> {
        let highest = (samples.map(\.glucose.mgdL) + forecast.map(\.glucose.mgdL) + [inRange.upper.mgdL, 250]).max() ?? 250
        let lowest = min(40, samples.map(\.glucose.mgdL).min() ?? 40)
        return GlucoseValue(mgdL: lowest).value(in: unit)...GlucoseValue(mgdL: highest * 1.06).value(in: unit)
    }

    private func axisLabel(_ v: Double?, unit: GlucoseUnit) -> String {
        guard let v else { return "" }
        return unit == .mmolL ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    private func summary(samples: [GlucoseSample], gaps: Int, inRange: UserRange, tight: UserRange, unit: GlucoseUnit) -> String {
        guard let minS = samples.min(by: { $0.glucose < $1.glucose }),
              let maxS = samples.max(by: { $0.glucose < $1.glucose }) else { return "No readings" }
        return "\(samples.count) readings, lowest \(minS.glucose.formatted(in: unit)), highest \(maxS.glucose.formatted(in: unit)) \(unit.symbol), \(gaps) gaps. Your range \(inRange.label(in: unit)), your tight range \(tight.label(in: unit)) \(unit.symbol)."
    }
}

/// An interval with no readings, longer than the gap policy allows to bridge.
private struct ChartGap: Identifiable {
    let start: Date
    let end: Date
    var id: Date { start }
    var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    static func find(segments: [ContinuousSegment], latest: GlucoseSample?, hasForecast: Bool, now: Date) -> [ChartGap] {
        var gaps: [ChartGap] = []
        for (a, b) in zip(segments, segments.dropFirst()) {
            if let end = a.samples.last?.measuredAt, let next = b.samples.first?.measuredAt {
                gaps.append(ChartGap(start: end, end: next))
            }
        }
        // Time after the newest reading counts as missing once it exceeds the gap policy.
        if !hasForecast, let latest, now.timeIntervalSince(latest.measuredAt) > GapPolicy.default.maxBridgedGap {
            gaps.append(ChartGap(start: latest.measuredAt, end: now))
        }
        return gaps
    }
}

/// Hatched gaps and leader labels, drawn over the plot. At most four labels, in fixed rows, so they never overlap.
private struct ChartAnnotations: View {
    let proxy: ChartProxy
    let unit: GlucoseUnit
    let gaps: [ChartGap]
    let latest: GlucoseSample?
    let forecastEnd: ForecastPoint?
    /// True when the forecast runs past the drawn part; the label then names the time of its end.
    let forecastCut: Bool
    let labelLane: CGFloat
    /// False in concise mode: the gaps stay hatched but carry no "No data" label.
    let showsGapLabels: Bool
    /// Height of the lanes between the chart and the gap labels (treatment markers, basal panel).
    let lanesBelow: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    private struct Leader: Identifiable {
        let id: String
        let text: String
        let x: CGFloat
        /// Top of the label.
        let labelY: CGFloat
        /// Where the leader line ends.
        let lineFrom: CGFloat
        let lineTo: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                let hatches = gaps.compactMap { rect(for: $0, in: plot) }
                let leaders = makeLeaders(plot: plot, height: geo.size.height)
                ZStack(alignment: .topLeading) {
                    ForEach(hatches.indices, id: \.self) { i in
                        MissingHatch()
                            .frame(width: hatches[i].width, height: hatches[i].height)
                            .offset(x: hatches[i].minX, y: hatches[i].minY)
                    }
                    Path { p in
                        for l in leaders {
                            p.move(to: CGPoint(x: l.x, y: l.lineFrom))
                            p.addLine(to: CGPoint(x: l.x, y: l.lineTo))
                        }
                    }
                    .stroke(theme.ink, lineWidth: 1 / displayScale)
                    // Each label sits in an overlay on a clear view of the chart's size. Labels outside the
                    // plot (above it, or in the marker lane below) then cannot grow the ZStack, which would
                    // shift every hatch, line and label down by the overflow.
                    ForEach(leaders) { l in
                        Color.clear.overlay(alignment: .topLeading) {
                            Text(l.text)
                                .plateLabel()
                                .lineLimit(1)
                                .fixedSize()
                                .alignmentGuide(.leading) { d in
                                    // Right edge on the leader, kept inside the chart.
                                    -min(max(l.x - d.width + 4, 0), max(geo.size.width - d.width, 0))
                                }
                                .alignmentGuide(.top) { _ in -l.labelY }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .preference(key: PlotXKey.self, value: PlotX(minX: plot.minX, width: plot.width, maxY: plot.maxY))
            }
        }
        .accessibilityHidden(true)
    }

    private func rect(for gap: ChartGap, in plot: CGRect) -> CGRect? {
        guard let x0 = proxy.position(forX: gap.start), let x1 = proxy.position(forX: gap.end) else { return nil }
        let lo = max(0, min(x0, x1)), hi = min(plot.width, max(x0, x1))
        guard hi > lo else { return nil }
        return CGRect(x: plot.minX + lo, y: plot.minY, width: hi - lo, height: plot.height)
    }

    private func point(_ date: Date, _ value: GlucoseValue, in plot: CGRect) -> CGPoint? {
        guard let x = proxy.position(forX: date), let y = proxy.position(forY: value.value(in: unit)) else { return nil }
        return CGPoint(x: plot.minX + x, y: plot.minY + y)
    }

    private func makeLeaders(plot: CGRect, height: CGFloat) -> [Leader] {
        var result: [Leader] = []
        let row1 = plot.minY - labelLane + 2
        let row2 = plot.minY - labelLane + 20
        if let f = forecastEnd, let p = point(f.date, f.glucose, in: plot) {
            let text = forecastCut
                ? "Loop forecast \(f.glucose.formatted(in: unit)) at \(f.date.formatted(date: .omitted, time: .shortened))"
                : "Loop forecast \(f.glucose.formatted(in: unit))"
            result.append(Leader(id: "forecast", text: text,
                                 x: p.x, labelY: row1, lineFrom: row1 + 14, lineTo: p.y - 3))
        }
        if let s = latest, let p = point(s.measuredAt, s.glucose, in: plot) {
            let time = s.measuredAt.formatted(date: .omitted, time: .shortened)
            result.append(Leader(id: "latest", text: "Latest \(s.glucose.formatted(in: unit)) · \(s.source) \(time)",
                                 x: p.x - 1, labelY: row2, lineFrom: row2 + 14, lineTo: p.y - 5))
        }
        // Gap labels sit in the marker lane below the axis. Newest two at most.
        for gap in gaps.suffix(showsGapLabels ? 2 : 0) {
            guard let r = rect(for: gap, in: plot) else { continue }
            let labelY = height + lanesBelow + 6
            result.append(Leader(id: "gap-\(gap.start.timeIntervalSince1970)", text: "No data \(gap.minutes) min",
                                 x: r.midX, labelY: labelY, lineFrom: plot.maxY, lineTo: labelY))
        }
        return result
    }
}

private struct ChartLegend: View {
    let hasForecast: Bool
    let hasGaps: Bool
    let hasTreatments: Bool
    let rangeLabel: String
    let tightLabel: String
    @Environment(\.theme) private var theme

    var body: some View {
        // Lines on one row, shaded areas on the next, so the legend stays two rows high.
        let lines = Group {
            item("Observed") { LineSwatch(dashed: false) }
            if hasForecast { item("Loop forecast") { LineSwatch(dashed: true) } }
            if hasGaps { item("No data") { MissingHatch().overlay(Rectangle().strokeBorder(theme.hair)) } }
        }
        let areas = Group {
            item("Range \(rangeLabel)") { theme.range.overlay(Rectangle().strokeBorder(theme.hair)) }
            item("Tight \(tightLabel)") { theme.tight }
        }
        let markers = Group {
            if hasTreatments {
                item("Carbs") { MarkerSwatch(kind: .carbs) }
                item("Bolus") { MarkerSwatch(kind: .bolus) }
                item("Automatic bolus") { MarkerSwatch(kind: .automatic) }
            }
        }
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) { lines }
                HStack(spacing: 14) { areas }
                HStack(spacing: 14) { markers }
            }
            VStack(alignment: .leading, spacing: 6) {
                lines
                areas
                markers
            }
        }
        .font(.caption)
        .foregroundStyle(theme.ink2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chartLegend")
    }

    private func item<S: View>(_ text: String, @ViewBuilder swatch: () -> S) -> some View {
        HStack(spacing: 5) {
            swatch().frame(width: 16, height: 10)
            Text(text).lineLimit(1).fixedSize()
        }
    }
}

/// Legend swatch for a treatment marker, drawn like the lane draws it.
private struct MarkerSwatch: View {
    enum Kind { case carbs, bolus, automatic }
    let kind: Kind
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            let x = size.width / 2, y = size.height / 2
            var p = Path()
            switch kind {
            case .carbs:
                p.move(to: CGPoint(x: x, y: y - 4)); p.addLine(to: CGPoint(x: x + 4, y: y + 3)); p.addLine(to: CGPoint(x: x - 4, y: y + 3)); p.closeSubpath()
                context.stroke(p, with: .color(theme.ink), lineWidth: 1.2)
            case .bolus:
                p.move(to: CGPoint(x: x, y: y + 4)); p.addLine(to: CGPoint(x: x + 4, y: y - 3)); p.addLine(to: CGPoint(x: x - 4, y: y - 3)); p.closeSubpath()
                context.fill(p, with: .color(theme.ink))
            case .automatic:
                p.move(to: CGPoint(x: x, y: y - 4)); p.addLine(to: CGPoint(x: x, y: y + 3))
                context.stroke(p, with: .color(theme.ink2), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        }
    }
}

private struct LineSwatch: View {
    let dashed: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            var p = Path()
            p.move(to: CGPoint(x: 0, y: size.height / 2))
            p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(p, with: .color(theme.ink),
                           style: StrokeStyle(lineWidth: dashed ? 1.4 : 1.8, dash: dashed ? [3, 3] : []))
        }
    }
}

// MARK: - Loop strips

private struct LoopStrips: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = store.deviceStatus {
                if let note = staleStatusNote(status) {
                    NoteView(kind: .warning, systemImage: "clock.badge.exclamationmark",
                             title: note.title, detail: note.detail)
                        .accessibilityIdentifier("deviceStatusStale")
                }
                RuledStrip(cells: loopCells(status))
                LoopKeyRows(now: now)
                RuledStrip(cells: pumpCells(status))
                Text(statusFootnote(status))
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            } else {
                LoopKeyRows(now: now)
                Hairline()
                Text("No device status received. \(store.connectionDescription)")
                    .font(.footnote)
                    .foregroundStyle(theme.ink2)
            }
        }
    }

    private func statusFootnote(_ s: DeviceStatusSummary) -> String {
        if s.isSynthetic {
            return "Demo device status: synthetic values, not from a pump. \(store.connectionDescription)"
        }
        let at = s.reportedAt.map {
            let m = minutes(since: $0, now: now)
            let age = m == 0 ? "less than 1 min ago" : "\(m) min ago"
            return "Device status uploaded \($0.formatted(date: .omitted, time: .shortened)), \(age). "
        } ?? "Upload time of the device status not reported. "
        return at + store.connectionDescription
    }

    /// Device status has its own age, separate from glucose: Loop can stop uploading while the CGM
    /// keeps arriving. Uses the same display-only stale threshold. Not an alarm.
    private func staleStatusNote(_ s: DeviceStatusSummary) -> (title: String, detail: String)? {
        guard !s.isSynthetic, let at = s.reportedAt,
              store.freshnessPolicy.classify(sourceTimestamp: at, now: now) == .stale else { return nil }
        let m = minutes(since: at, now: now)
        return ("Loop status is \(m) min old",
                "IOB, COB, the forecast and pump values below are from \(at.formatted(date: .omitted, time: .shortened)) and may be out of date. Check the Loop app.")
    }

    private func loopCells(_ s: DeviceStatusSummary) -> [StripCell] {
        let unit = store.unit
        let iob: StripCell = s.iobUnits.map { v in
            StripCell(label: "IOB", value: signed(v, digits: 2), unit: "U",
                      note: v < 0 ? "negative is valid" : nil,
                      spoken: "\(v < 0 ? "minus " : "")\(String(format: "%.2f", abs(v))) units")
        } ?? unavailable("IOB")
        let cob: StripCell = s.cobGrams.map { StripCell(label: "COB", value: String(format: "%.0f", $0), unit: "g", spoken: "\(Int($0)) grams") }
            ?? unavailable("COB")
        let eventual: StripCell = store.forecast.last.map {
            StripCell(label: "Eventual", value: $0.glucose.formatted(in: unit), note: "\(unit.symbol) · forecast",
                      spoken: "\($0.glucose.formatted(in: unit)) \(unit.symbol)")
        } ?? unavailable("Eventual")
        let loop: StripCell = s.loopCompletedAt.map {
            let m = minutes(since: $0, now: now)
            return StripCell(label: "Loop", value: "\(m)", unit: "min", note: "last cycle", spoken: "\(m) minutes ago")
        } ?? unavailable("Loop")
        return [iob, cob, eventual, loop]
    }

    private func pumpCells(_ s: DeviceStatusSummary) -> [StripCell] {
        [
            s.reservoirUnits.map { StripCell(label: "Reservoir", value: String(format: "%.0f", $0), unit: "U") }
                ?? notReported("Reservoir"),
            s.podExpiresAt.map { StripCell(label: "Pod", value: $0.formatted(date: .omitted, time: .shortened), note: "expires") }
                ?? notReported("Pod"),
        ]
    }

    private func unavailable(_ label: String) -> StripCell {
        StripCell(label: label, value: "—", note: "unavailable", spoken: "unavailable")
    }

    private func notReported(_ label: String) -> StripCell {
        StripCell(label: label, value: "—", note: "not reported", spoken: "not reported")
    }

    private func signed(_ v: Double, digits: Int) -> String {
        let text = String(format: "%.\(digits)f", abs(v))
        return v < 0 ? "−\(text)" : text
    }
}

/// Basal, Loop target and Profile as key rows (ADR 0006, PR C): a 92 pt label column, the value,
/// and a plain-words detail. Rates are as set by Loop or scheduled, never "delivered".
private struct LoopKeyRows: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            row("Basal", basal, id: "basalRow")
            row("Loop target", target, id: "loopTargetRow")
            row("Profile", profile, id: "profileRow")
        }
        .overlay(alignment: .top) { Hairline() }
    }

    private typealias Line = (value: String, detail: String)

    private var basal: Line {
        switch BasalTimeline.state(at: now, log: store.treatments, profile: store.profile) {
        case .suspended(let since):
            return ("Suspended", "since \(LiveFormat.time(since)), as reported by Loop")
        case .temp(let rate, _, let endsAt, let scheduled):
            var detail = "temp, set by Loop · until \(LiveFormat.time(endsAt))"
            if let scheduled { detail += " · scheduled \(LiveFormat.rate(scheduled))" }
            return ("\(LiveFormat.rate(rate)) U/h", detail)
        case .scheduled(let rate, _):
            return ("\(LiveFormat.rate(rate)) U/h", "scheduled · no temp basal running")
        case .unknown:
            if let rate = store.deviceStatus?.tempBasalUnitsPerHour {
                return ("\(LiveFormat.rate(rate)) U/h", "temp, from Loop status · schedule not reported")
            }
            return ("—", "not reported")
        }
    }

    private var target: Line {
        let unit = store.unit
        switch LoopTarget.at(now, log: store.treatments, profile: store.profile) {
        case .override(let name, let range, let endsAt, let scheduled):
            var detail = "override\(name.map { " \($0)" } ?? "") · \(endsAt.map { "until \(LiveFormat.time($0))" } ?? "no end set")"
            if let scheduled { detail += " · profile \(scheduled.label(in: unit))" }
            return (range.map { "\($0.label(in: unit)) \(unit.symbol)" } ?? "range not reported", detail)
        case .profile(let range, _):
            return ("\(range.label(in: unit)) \(unit.symbol)", "from the profile · not your range")
        case .unknown:
            return ("—", "not reported")
        }
    }

    private var profile: Line {
        guard let p = store.profile else { return ("—", "not reported") }
        let since = p.startAt.map { "active since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "start not reported"
        return (p.name, since + " · as uploaded by Loop")
    }

    @ViewBuilder
    private func row(_ label: String, _ line: Line, id: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Text(label).plateLabel()
                .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? nil : 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(theme.ink)
                Text(line.detail).font(.footnote).foregroundStyle(theme.ink2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(line.value), \(line.detail)")
        .accessibilityIdentifier(id)
    }
}

/// Whole minutes between a source timestamp and now, never negative.
func minutes(since date: Date, now: Date) -> Int {
    max(0, Int(now.timeIntervalSince(date) / 60))
}
