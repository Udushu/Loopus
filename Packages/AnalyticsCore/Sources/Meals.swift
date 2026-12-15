import Domain
import Foundation

/// How carb entries become meals and how long each one is followed. Chosen by the user.
public struct MealOptions: Sendable, Hashable, Codable {
    public static let groupingChoices = [0, 15, 30]
    public static let observationChoices = [2, 3, 4]
    public static let `default` = MealOptions(groupingMinutes: 15, observationHours: 3)!

    /// Entries at most this long after the first entry belong to the same meal.
    public let groupingMinutes: Int
    public let observationHours: Int

    /// Nil unless both are one of the choices.
    public init?(groupingMinutes: Int, observationHours: Int) {
        guard Self.groupingChoices.contains(groupingMinutes), Self.observationChoices.contains(observationHours) else { return nil }
        self.groupingMinutes = groupingMinutes
        self.observationHours = observationHours
    }
}

/// What can explain, or make unreliable, the values of one meal.
public enum MealFlag: Sendable, Hashable {
    case overlapsMeal
    case noBaseline
    case gap(TimeInterval)
    case startedLow
    case override
    case suspension
    case bolusAmountUnknown
    case logged(LoggedEvent.Kind)
}

/// When glucose came back to its value before the meal. Times are seconds after the meal.
public enum ReturnToBaseline: Sendable, Hashable {
    /// Everything since the peak was observed.
    case at(TimeInterval)
    /// Back at the latest by then: part of the time since the peak was not observed.
    case by(TimeInterval)
    case notWithinWindow
    /// Glucose never went above the baseline.
    case neverAbove
    case unknown
}

/// Glucose after one logged meal (`analysis.meals` v1, ADR 0009). Descriptive: nothing here says what
/// caused a change, and nothing is dosing or timing advice.
public struct MealEpisode: Sendable, Hashable, Identifiable {
    public static let metricID = "analysis.meals"
    public static let metricVersion = 1
    public static let baselineWindow: TimeInterval = 15 * 60
    /// Boluses up to this long before the meal are listed with it.
    public static let bolusLead: TimeInterval = 30 * 60

    public struct Peak: Sendable, Hashable {
        public let at: Date
        public let mgdL: Double
    }

    public let id: String
    /// The first carb entry.
    public let at: Date
    public let grams: Double
    public let entryCount: Int
    /// From the meal to the end of the observation window.
    public let interval: HalfOpenDateInterval
    /// False while the observation window is still running. Then no result is given.
    public let isFinished: Bool
    public let observedDuration: TimeInterval
    /// Median of the readings in the 15 minutes before the meal.
    public let baselineMgdL: Double?
    public let peak: Peak?
    /// The lowest observed value after the meal.
    public let lowestMgdL: Double?
    /// Area above the baseline in mg/dL · min. Nil unless the whole window was observed.
    public let areaAboveBaseline: Double?
    public let returnToBaseline: ReturnToBaseline
    /// Boluses from 30 minutes before the meal to the end of the window, oldest first.
    public let boluses: [BolusRecord]
    /// Carb entries over the same time, those of other meals included.
    public let carbs: [CarbRecord]
    /// What the user entered over the same time, with carbs and bolus together where they were entered together.
    public let entries: [MealEntry]
    /// Insulin over the same time as `boluses`.
    public let insulin: InsulinTally
    /// What was still active before the meal bolus (`insulin.onboard`).
    public let insulinBefore: PreMealInsulin
    public let flags: [MealFlag]

    public var isFullyObserved: Bool { observedDuration >= interval.duration - 1 }
    public var riseMgdL: Double? {
        guard let baselineMgdL, let peak else { return nil }
        return peak.mgdL - baselineMgdL
    }
    public var timeToPeak: TimeInterval? { peak.map { $0.at.timeIntervalSince(at) } }
    /// Enters the summary: finished, with a baseline, fully observed and apart from other meals.
    public var isComparable: Bool {
        isFinished && baselineMgdL != nil && isFullyObserved && !flags.contains(.overlapsMeal)
    }
}

public struct MealReport: Sendable {
    public let options: MealOptions
    /// Newest first.
    public let meals: [MealEpisode]

    public var finished: [MealEpisode] { meals.filter(\.isFinished) }
    public var comparable: [MealEpisode] { meals.filter(\.isComparable) }
    public var medianRiseMgdL: Double? { Self.median(comparable.compactMap(\.riseMgdL)) }
    public var medianTimeToPeak: TimeInterval? { Self.median(comparable.compactMap(\.timeToPeak)) }
    public var medianAreaAboveBaseline: Double? { Self.median(comparable.compactMap(\.areaAboveBaseline)) }
    /// Comparable meals back at their baseline within the window (or never above it).
    public var returnedCount: Int {
        comparable.filter { $0.returnToBaseline != .notWithinWindow && $0.returnToBaseline != .unknown }.count
    }

    /// How far before a meal insulin still counts.
    public static func insulinLookback(_ type: InsulinType) -> TimeInterval {
        MealEpisode.bolusLead + InsulinActionCurve(type).duration
    }

    private static func median(_ values: [Double]) -> Double? { AGP.percentile(values.sorted(), 50) }

    /// `interval` ends now. `samples` and `timeline` hold the same readings, `inputs` the treatments.
    /// All of them may start before the interval, so a meal just before it is seen as an overlap.
    /// `basal` should start `insulinLookback` before it, or insulin on board is unknown for the first meals.
    public init(samples: [GlucoseSample], timeline: GlucoseTimeline, basal: BasalReconstruction, inputs: InsulinInputs,
                interval: HalfOpenDateInterval, options: MealOptions = .default,
                insulinType: InsulinType = .default, reportedIOB: [ReportedIOB] = []) {
        self.options = options
        let log = inputs.log
        let readings = GlucoseTimeline.uniqueReadings(samples)
        let length = Double(options.observationHours) * 3600
        let grouping = Double(options.groupingMinutes) * 60

        // Grouping counts from the first entry of a meal, so a row of snacks does not become one meal.
        var groups: [[CarbRecord]] = []
        for c in log.carbs {
            if let first = groups.last?.first, c.at.timeIntervalSince(first.at) <= grouping {
                groups[groups.count - 1].append(c)
            } else {
                groups.append([c])
            }
        }
        let suspensions = BasalTimeline.suspensions(log)
        let links = BolusCarbLinks(log)

        var result: [MealEpisode] = []
        for (i, group) in groups.enumerated() {
            let at = group[0].at
            guard interval.contains(at) else { continue }
            let window = HalfOpenDateInterval(start: at, end: at.addingTimeInterval(length))!
            let finished = window.end <= interval.end
            let pieces = finished ? timeline.pieces(in: window) : []
            let observed = pieces.reduce(0.0) { $0 + $1.duration }
            let full = observed >= length - 1

            // A reading at the time of the meal still counts as before it.
            let before = HalfOpenDateInterval(start: at.addingTimeInterval(-MealEpisode.baselineWindow), end: at.addingTimeInterval(0.001))!
            let baseline = Self.median(readings.slice(in: before, by: { $0.measuredAt }).map { $0.glucose.mgdL })
            let peak = Self.peak(pieces)
            var area: Double?
            if let baseline, finished, full {
                area = pieces.reduce(0.0) { $0 + Self.area(of: $1, above: baseline) } / 60
            }

            let doses = HalfOpenDateInterval(start: at.addingTimeInterval(-MealEpisode.bolusLead), end: window.end)!
            let tally = InsulinTally(basal: basal, log: log, parts: [doses])

            var flags: [MealFlag] = []
            let previousIsClose = i > 0 && at.timeIntervalSince(groups[i - 1][0].at) < length
            let nextIsClose = i + 1 < groups.count && groups[i + 1][0].at < window.end
            if previousIsClose || nextIsClose { flags.append(.overlapsMeal) }
            if baseline == nil { flags.append(.noBaseline) }
            if finished, !full { flags.append(.gap(length - observed)) }
            if let baseline, baseline < GlucoseEpisode.Kind.low.limitMgdL { flags.append(.startedLow) }
            if !log.overrideSpans(in: window).isEmpty { flags.append(.override) }
            if suspensions.contains(where: { $0.start < window.end && ($0.end ?? .distantFuture) > window.start }) { flags.append(.suspension) }
            if tally.unquantifiedBoluses > 0 { flags.append(.bolusAmountUnknown) }
            let logged = Set(log.events.slice(in: window, by: { $0.at }).map { $0.kind })
            for kind in LoggedEvent.Kind.allCases where logged.contains(kind) { flags.append(.logged(kind)) }

            result.append(MealEpisode(
                id: group[0].id, at: at, grams: group.reduce(0) { $0 + $1.grams }, entryCount: group.count,
                interval: window, isFinished: finished, observedDuration: observed, baselineMgdL: baseline, peak: peak,
                lowestMgdL: pieces.map { min($0.startMgdL, $0.endMgdL) }.min(),
                areaAboveBaseline: area,
                returnToBaseline: Self.returnTime(pieces, baseline: baseline, peak: peak, window: window),
                boluses: Array(log.boluses.slice(in: doses, by: { $0.at })),
                carbs: Array(log.carbs.slice(in: doses, by: { $0.at })),
                entries: MealEntry.list(log, links: links, in: doses, mealCarbs: Set(group.map(\.id))),
                insulin: tally,
                insulinBefore: PreMealInsulin(mealAt: at, insulinType: insulinType, basal: basal, inputs: inputs, reportedIOB: reportedIOB),
                flags: flags))
        }
        meals = result.reversed()
    }

    /// The first time of the highest value.
    static func peak(_ pieces: [GlucosePiece]) -> MealEpisode.Peak? {
        guard let first = pieces.first else { return nil }
        var best = MealEpisode.Peak(at: first.start, mgdL: first.startMgdL)
        for p in pieces {
            if p.startMgdL > best.mgdL { best = MealEpisode.Peak(at: p.start, mgdL: p.startMgdL) }
            if p.endMgdL > best.mgdL { best = MealEpisode.Peak(at: p.end, mgdL: p.endMgdL) }
        }
        return best
    }

    /// Area between the line and the baseline where the line is above it, in mg/dL · s.
    static func area(of p: GlucosePiece, above baseline: Double) -> Double {
        let a = p.startMgdL - baseline, b = p.endMgdL - baseline
        if a >= 0, b >= 0 { return p.duration * (a + b) / 2 }
        if a <= 0, b <= 0 { return 0 }
        let top = max(a, b)
        return p.duration * (top / abs(a - b)) * top / 2
    }

    static func returnTime(_ pieces: [GlucosePiece], baseline: Double?, peak: MealEpisode.Peak?,
                           window: HalfOpenDateInterval) -> ReturnToBaseline {
        guard let baseline, let peak else { return .unknown }
        let total = pieces.reduce(0.0) { $0 + $1.duration }
        if peak.mgdL <= baseline { return total >= window.duration - 1 ? .neverAbove : .unknown }
        var observed: TimeInterval = 0
        for p in pieces where p.start >= peak.at {
            let back: Date
            if p.startMgdL <= baseline {
                back = p.start
            } else if p.endMgdL <= baseline {
                back = p.start.addingTimeInterval(p.duration * (p.startMgdL - baseline) / (p.startMgdL - p.endMgdL))
            } else {
                observed += p.duration
                continue
            }
            let seen = observed + back.timeIntervalSince(p.start)
            let elapsed = back.timeIntervalSince(window.start)
            return back.timeIntervalSince(peak.at) - seen <= 1 ? .at(elapsed) : .by(elapsed)
        }
        return window.end.timeIntervalSince(peak.at) - observed <= 1 ? .notWithinWindow : .unknown
    }
}
