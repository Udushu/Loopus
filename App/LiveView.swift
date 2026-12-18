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
                            .padding(.top, 8)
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
            // A current reading is the expected state: the age above already says it (ADR 0006).
            if freshness != .current {
                FreshnessLabel(freshness: freshness, policy: store.freshnessPolicy, syncedAt: store.lastSuccessfulSync)
            }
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
/// Live shows it only when the reading is not current.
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
    @AppStorage(SettingsKey.chartScale) private var scale = ChartScale.automatic
    @AppStorage(SettingsKey.chartTime) private var timeAxis = ChartTimeAxis.clock
    /// Concise chart (Settings › Live chart, ADR 0006): hides the legend and the "No data" labels.
    /// The gap hatching and the chart summary for VoiceOver stay.
    @AppStorage(SettingsKey.conciseChart) private var conciseSetting = false
    private var concise: Bool { conciseSetting || LaunchOptions.conciseChart }
    @AppStorage(SettingsKey.readingDots) private var readingDots = true
    @AppStorage(SettingsKey.highLowValues) private var highLowValues = true
    /// Space for a high or low value between its reading and the edge of the plot.
    @ScaledMetric(relativeTo: .caption2) private var valueRoom: CGFloat = 20
    /// The plot's horizontal frame, reported by the overlay, so the lanes below share its time axis.
    @State private var plotX: PlotX?
    /// The tapped marker, shown in one detail line under the lanes.
    @State private var selection: ChartSelection?
    /// The reading under the finger: touch and hold, then slide along the chart (or tap a reading).
    @State private var pickedReading: GlucoseSample?
    let hours: Int
    let now: Date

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
        // The end of Loop's full forecast is in Eventual below, so the chart does not label it.
        let forecastLimit = now.addingTimeInterval(Double(hours) * 3600 / 2)
        let forecast = store.forecast.filter { $0.date <= forecastLimit }
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let end = max(now, forecast.last?.date ?? now)
        let inRange = ranges.inRange
        let tight = ranges.tightRange
        let gaps = ChartGap.find(segments: segments, latest: samples.last, hasForecast: !forecast.isEmpty, now: now)
        let extremes = highLowValues ? GlucoseExtremes(samples) : nil
        // Readings are 5 minutes apart: about 6 pt in the 3 h view, too close for dots in longer ones.
        let showsDots = readingDots && hours <= 3
        let limits = scale.domain(readings: samples.map(\.glucose), forecast: forecast.map(\.glucose), rangeUpper: inRange.upper,
                                  labelRoom: extremes == nil ? nil : Double(min(valueRoom, 28) / plotHeight))
        let yDomain = GlucoseValue(mgdL: limits.lowerBound).value(in: unit)...GlucoseValue(mgdL: limits.upperBound).value(in: unit)
        // Labels need about 14 pt each.
        let yTicks = scale.ticks(rangeLower: inRange.lower, rangeUpper: inRange.upper, tightUpper: tight.upper,
                                 in: limits, minimumGap: Double(14 / plotHeight))
            .map { GlucoseValue(mgdL: $0).value(in: unit) }
        // The shading stops at the edge of the plot when a range is wider than a fixed scale.
        let shaded = { (value: GlucoseValue) in min(max(value.value(in: unit), yDomain.lowerBound), yDomain.upperBound) }
        let boluses = store.treatments.boluses(from: start, to: now.addingTimeInterval(60))
        let carbs = store.treatments.carbs(from: start, to: now.addingTimeInterval(60))
        let hasTreatments = !boluses.isEmpty || !carbs.isEmpty
        let treatments = store.treatments
        let tempSteps = BasalTimeline.tempSteps(treatments, from: start, to: now)
        let scheduledSteps = BasalTimeline.scheduledSteps(store.profile, from: start, to: now)
        let suspensions = BasalTimeline.suspensions(treatments).filter { ($0.end ?? now) > start && $0.start < now }
        let hasBasal = !tempSteps.isEmpty || !scheduledSteps.isEmpty || !suspensions.isEmpty
        // Order under the plot: hour labels, treatment markers, basal panel (ADR 0006).
        let lanesBelow = (hasTreatments ? TreatmentLane.height : 0) + (hasBasal ? BasalLane.height : 0)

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
                // The lanes are separate views, not padding on the chart: padding shifted the
                // overlay's drawing against the plot frame by the padding height.
                VStack(spacing: 0) {
                    Chart {
                        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                      yStart: .value("Range low", shaded(inRange.lower)),
                                      yEnd: .value("Range high", shaded(inRange.upper)))
                            .foregroundStyle(theme.range)
                        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                                      yStart: .value("Tight low", shaded(tight.lower)),
                                      yEnd: .value("Tight high", shaded(tight.upper)))
                            .foregroundStyle(theme.tight)
                        // One series per continuous segment, so a gap is never bridged.
                        ForEach(segments) { segment in
                            ForEach(segment.samples) { s in
                                LineMark(x: .value("Time", s.measuredAt),
                                         y: .value("Glucose", s.glucose.value(in: unit)),
                                         series: .value("Series", "Observed \(segment.id)"))
                                    .foregroundStyle(theme.ink)
                                    .lineStyle(StrokeStyle(lineWidth: showsDots ? 1.2 : 1.8, lineCap: .round, lineJoin: .round))
                            }
                        }
                        // The line gets thinner under the dots, so each reading stands out.
                        if showsDots {
                            ForEach(samples) { s in
                                PointMark(x: .value("Time", s.measuredAt), y: .value("Glucose", s.glucose.value(in: unit)))
                                    .symbolSize(14)
                                    .foregroundStyle(theme.ink)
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
                    .chartXAxis { timeMarks(start: start, end: end, latest: samples.last?.measuredAt) }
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
                        // The high and low values make way for the reading callout.
                        ChartAnnotations(proxy: proxy, unit: unit, gaps: gaps,
                                         extremes: pickedReading == nil ? extremes : nil,
                                         showsGapLabels: !concise, lanesBelow: lanesBelow)
                        ReadingPicker(proxy: proxy, samples: samples, unit: unit, picked: $pickedReading)
                    }
                    .sensoryFeedback(.selection, trigger: pickedReading?.id)
                    .frame(height: plotHeight + 24)
                    .accessibilityElement()
                    .accessibilityLabel("Glucose chart, last \(hours) hours")
                    .accessibilityValue(summary(samples: samples, gaps: gaps.count, inRange: inRange, tight: tight, unit: unit))
                    .accessibilityIdentifier("glucoseChart")
                    // Treatment markers on the plot's time axis, right under the hour labels (ADR 0006).
                    if hasTreatments {
                        Color.clear
                            .frame(height: TreatmentLane.height)
                            .overlay {
                                if let plotX {
                                    TreatmentLane(boluses: boluses, carbs: carbs, start: start, end: end,
                                                  plot: plotX, selection: $selection)
                                }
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
        .onChange(of: hours) {
            selection = nil
            pickedReading = nil
        }
    }

    /// Clock hours, or hours from the current reading (Settings › Live chart › Time axis).
    @AxisContentBuilder
    private func timeMarks(start: Date, end: Date, latest: Date?) -> some AxisContent {
        let step = hours >= 24 ? 4 : hours >= 12 ? 2 : 1
        // `.aligned` keeps the first and last labels inside the plot instead of clipping them.
        if timeAxis == .relative {
            let zero = ChartTimeAxis.zero(latest: latest, freshness: store.freshnessPolicy.classify(sourceTimestamp: latest, now: now), now: now)
            let dates = ChartTimeAxis.hours(from: start, to: end, zero: zero, step: step).map { zero.addingTimeInterval(Double($0) * 3600) }
            AxisMarks(preset: .aligned, values: dates) { value in
                AxisTick().foregroundStyle(theme.hair)
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(ChartTimeAxis.label(hours: Int((date.timeIntervalSince(zero) / 3600).rounded())))
                    }
                }
                .foregroundStyle(theme.ink2)
            }
        } else {
            AxisMarks(preset: .aligned, values: .stride(by: .hour, count: step)) { _ in
                AxisTick().foregroundStyle(theme.hair)
                AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                    .foregroundStyle(theme.ink2)
            }
        }
    }

    private func axisLabel(_ v: Double?, unit: GlucoseUnit) -> String {
        guard let v else { return "" }
        return unit == .mmolL ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    private func summary(samples: [GlucoseSample], gaps: Int, inRange: UserRange, tight: UserRange, unit: GlucoseUnit) -> String {
        guard let extremes = GlucoseExtremes(samples) else { return "No readings" }
        return "\(samples.count) readings, lowest \(extremes.lowest.glucose.formatted(in: unit)), highest \(extremes.highest.glucose.formatted(in: unit)) \(unit.symbol), \(gaps) gaps. Your range \(inRange.label(in: unit)), your tight range \(tight.label(in: unit)) \(unit.symbol)."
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

/// Hatched gaps with their labels, and the highest and lowest values, drawn over the plot. The latest reading and the forecast have no label
/// here: the header and the Eventual cell already state them (ADR 0006, owner feedback 2026-12-16).
private struct ChartAnnotations: View {
    let proxy: ChartProxy
    let unit: GlucoseUnit
    let gaps: [ChartGap]
    /// Nil when Settings › Live chart › High and low values is off.
    let extremes: GlucoseExtremes?
    /// False in concise mode: the gaps stay hatched but carry no "No data" label.
    let showsGapLabels: Bool
    /// Height of the lanes between the chart and the gap labels (treatment markers, basal panel).
    let lanesBelow: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale

    private struct GapLabel: Identifiable {
        let id: Date
        let text: String
        let x: CGFloat
        /// Where the leader line starts: the bottom of the plot.
        let lineFrom: CGFloat
        /// Top of the label, where the leader line ends.
        let labelY: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                let hatches = gaps.compactMap { rect(for: $0, in: plot) }
                let labels = makeLabels(plot: plot, height: geo.size.height)
                ZStack(alignment: .topLeading) {
                    ForEach(hatches.indices, id: \.self) { i in
                        MissingHatch()
                            .frame(width: hatches[i].width, height: hatches[i].height)
                            .offset(x: hatches[i].minX, y: hatches[i].minY)
                    }
                    Path { p in
                        for l in labels {
                            p.move(to: CGPoint(x: l.x, y: l.lineFrom))
                            p.addLine(to: CGPoint(x: l.x, y: l.labelY))
                        }
                    }
                    .stroke(theme.ink, lineWidth: 1 / displayScale)
                    // Each label sits in an overlay on a clear view of the chart's size. Labels below the
                    // plot then cannot grow the ZStack, which would shift every hatch, line and label.
                    ForEach(labels) { l in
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
                    if let extremes {
                        valueLabel(extremes.highest, above: true, in: plot)
                        // A flat line has one value, so it gets one label.
                        if extremes.lowest.glucose.formatted(in: unit) != extremes.highest.glucose.formatted(in: unit) {
                            valueLabel(extremes.lowest, above: false, in: plot)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .preference(key: PlotXKey.self, value: PlotX(minX: plot.minX, width: plot.width))
            }
        }
        .accessibilityHidden(true)
    }

    /// A plain value right above or below its reading, centred on it and kept inside the plot's width.
    @ViewBuilder
    private func valueLabel(_ sample: GlucoseSample, above: Bool, in plot: CGRect) -> some View {
        if let x = proxy.position(forX: sample.measuredAt),
           let y = proxy.position(forY: sample.glucose.value(in: unit)) {
            let offset: CGFloat = 5
            Color.clear.overlay(alignment: .topLeading) {
                Text(sample.glucose.formatted(in: unit))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .alignmentGuide(.leading) { d in
                        -min(max(plot.minX + x - d.width / 2, plot.minX), max(plot.maxX - d.width, plot.minX))
                    }
                    .alignmentGuide(.top) { d in
                        -(plot.minY + y + (above ? -offset - d.height : offset))
                    }
            }
        }
    }

    private func rect(for gap: ChartGap, in plot: CGRect) -> CGRect? {
        guard let x0 = proxy.position(forX: gap.start), let x1 = proxy.position(forX: gap.end) else { return nil }
        let lo = max(0, min(x0, x1)), hi = min(plot.width, max(x0, x1))
        guard hi > lo else { return nil }
        return CGRect(x: plot.minX + lo, y: plot.minY, width: hi - lo, height: plot.height)
    }

    /// Gap labels sit in their own lane below the others. Newest two at most.
    private func makeLabels(plot: CGRect, height: CGFloat) -> [GapLabel] {
        guard showsGapLabels else { return [] }
        return gaps.suffix(2).compactMap { gap in
            guard let r = rect(for: gap, in: plot) else { return nil }
            return GapLabel(id: gap.start, text: "No data \(gap.minutes) min",
                            x: r.midX, lineFrom: plot.maxY, labelY: height + lanesBelow + 6)
        }
    }
}

/// Touch and hold the chart, then slide: the callout latches to the nearest reading and shows its
/// value and time. Lift the finger and the callout stays; tap the same reading to close it, or tap
/// another one to move it. The hold before the slide keeps vertical scrolling of the screen working.
/// Only measured readings are picked, never the forecast or a point inside a gap (ADR 0016).
private struct ReadingPicker: View {
    let proxy: ChartProxy
    /// Sorted by time, oldest first.
    let samples: [GlucoseSample]
    let unit: GlucoseUnit
    @Binding var picked: GlucoseSample?
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            LongPressGesture(minimumDuration: 0.25)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    if case .second(true, let drag?) = value {
                                        picked = reading(at: drag.location.x, plot: plot)
                                    }
                                }
                        )
                        .onTapGesture { location in
                            let tapped = reading(at: location.x, plot: plot)
                            picked = tapped == picked ? nil : tapped
                        }
                    if let picked {
                        callout(for: picked, in: plot)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .accessibilityHidden(true)
    }

    private func reading(at x: CGFloat, plot: CGRect) -> GlucoseSample? {
        let clamped = min(max(x, plot.minX), plot.maxX)
        guard let date = proxy.value(atX: clamped - plot.minX, as: Date.self) else { return nil }
        return GlucoseSample.nearest(to: date, in: samples)
    }

    /// A rule through the plot at the reading, a ring on it, and a small plate with value and time.
    /// The plate sits above the reading, or below it when there is no room above, and stays inside the plot.
    @ViewBuilder
    private func callout(for sample: GlucoseSample, in plot: CGRect) -> some View {
        if let px = proxy.position(forX: sample.measuredAt),
           let py = proxy.position(forY: sample.glucose.value(in: unit)) {
            let x = plot.minX + px, y = plot.minY + py
            let gap: CGFloat = 10
            Path { p in
                p.move(to: CGPoint(x: x, y: plot.minY))
                p.addLine(to: CGPoint(x: x, y: plot.maxY))
            }
            .stroke(theme.ink2, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            .allowsHitTesting(false)
            Circle()
                .fill(theme.ground)
                .overlay(Circle().stroke(theme.accent, lineWidth: 2))
                .frame(width: 11, height: 11)
                .offset(x: x - 5.5, y: y - 5.5)
                .allowsHitTesting(false)
            Color.clear.overlay(alignment: .topLeading) {
                VStack(spacing: 1) {
                    Text("\(sample.glucose.formatted(in: unit)) \(unit.symbol)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                    Text(LiveFormat.time(sample.measuredAt))
                        .font(.caption2)
                        .foregroundStyle(theme.ink2)
                }
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.plate, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.hair, lineWidth: 1))
                .alignmentGuide(.leading) { d in
                    -min(max(x - d.width / 2, plot.minX), max(plot.maxX - d.width, plot.minX))
                }
                .alignmentGuide(.top) { d in
                    let above = y - gap - d.height
                    return -(above >= plot.minY ? above : min(y + gap, plot.maxY - d.height))
                }
            }
            .allowsHitTesting(false)
        }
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

    /// What applies now, then a short detail beside it. VoiceOver gets the full wording, because it
    /// cannot see the rows together.
    private struct Line {
        let value: String
        var detail: String?
        let spoken: String
    }

    private static let notReported = Line(value: "—", detail: "not reported", spoken: "not reported")

    private var basal: Line {
        switch BasalTimeline.state(at: now, log: store.treatments, profile: store.profile) {
        case .suspended(let since):
            return Line(value: "Suspended", detail: "since \(LiveFormat.time(since))",
                        spoken: "Suspended since \(LiveFormat.time(since)), as reported by Loop")
        case .temp(let rate, _, let endsAt, let scheduled):
            let value = "\(LiveFormat.rate(rate)) U/h"
            let plan = scheduled.map { "scheduled \(LiveFormat.rate($0))" }
            return Line(value: value,
                        detail: ["until \(LiveFormat.shortTime(endsAt))", plan].compactMap { $0 }.joined(separator: " · "),
                        spoken: ["\(value), temp, set by Loop", "until \(LiveFormat.time(endsAt))", plan].compactMap { $0 }.joined(separator: ", "))
        case .scheduled(let rate, _):
            let value = "\(LiveFormat.rate(rate)) U/h"
            return Line(value: value, detail: "scheduled", spoken: "\(value), scheduled, no temp basal running")
        case .unknown:
            guard let rate = store.deviceStatus?.tempBasalUnitsPerHour else { return Self.notReported }
            let value = "\(LiveFormat.rate(rate)) U/h"
            return Line(value: value, detail: "temp · schedule not reported",
                        spoken: "\(value), temp, from Loop status, schedule not reported")
        }
    }

    private var target: Line {
        let unit = store.unit
        switch LoopTarget.at(now, log: store.treatments, profile: store.profile) {
        case .override(let name, let range, _, let scheduled):
            // The Profile row names the override and says when it ends.
            let value = range.map { "\($0.label(in: unit)) \(unit.symbol)" }
            let plan = scheduled.map { "scheduled \($0.label(in: unit))" }
            return Line(value: value ?? "—",
                        detail: [value == nil ? "not reported" : nil, plan ?? "override"].compactMap { $0 }.joined(separator: " · "),
                        spoken: [value ?? "range not reported", "override\(name.map { " \($0)" } ?? "")", plan].compactMap { $0 }.joined(separator: ", "))
        case .profile(let range, _):
            let value = "\(range.label(in: unit)) \(unit.symbol)"
            return Line(value: value, detail: "scheduled", spoken: "\(value), scheduled, from the profile")
        case .unknown:
            return Self.notReported
        }
    }

    /// The profile by name alone. A Nightscout profile has no end time: what ends is an override, so a
    /// running override takes the row and says when.
    private var profile: Line {
        if case .override(let name, _, let endsAt, _) = LoopTarget.at(now, log: store.treatments, profile: store.profile) {
            let end = endsAt.map { "until \(LiveFormat.time($0))" } ?? "no end set"
            let over = store.profile.map { ", over profile \($0.name)" } ?? ""
            return Line(value: name ?? "Override", detail: name == nil ? end : "override · \(end)",
                        spoken: "\(name.map { "\($0), override" } ?? "Override"), \(end)\(over)")
        }
        guard let p = store.profile else { return Self.notReported }
        return Line(value: p.name, spoken: p.name)
    }

    @ViewBuilder
    private func row(_ label: String, _ line: Line, id: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        let value = Text(line.value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(theme.ink)
        let detail = line.detail.map { Text($0).font(.footnote).monospacedDigit().foregroundStyle(theme.ink2) }
        layout {
            Text(label).plateLabel()
                .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? nil : 92, alignment: .leading)
            // One line. Larger text or a long name puts the detail below instead of cutting it off.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    value.fixedSize()
                    detail?.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    value
                    detail
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(line.spoken)
        .accessibilityIdentifier(id)
    }
}

/// Whole minutes between a source timestamp and now, never negative.
func minutes(since date: Date, now: Date) -> Int {
    max(0, Int(now.timeIntervalSince(date) / 60))
}
