import Domain
import Foundation

/// How much of a dose is still active after some time: the exponential curve with the presets that
/// Loop uses (LoopKit `ExponentialInsulinModelPreset`). A population curve, not the user's own.
public struct InsulinActionCurve: Sendable, Hashable {
    /// Time of action after the delay.
    public let action: TimeInterval
    public let peak: TimeInterval
    public let delay: TimeInterval

    public init(_ type: InsulinType) {
        action = 360 * 60
        delay = 10 * 60
        switch type {
        case .fiasp, .lyumjev: peak = 55 * 60
        case .rapidActing: peak = 75 * 60
        }
    }

    /// After this time nothing of a dose is left.
    public var duration: TimeInterval { action + delay }

    /// The part of a dose still active, 1 to 0, `elapsed` seconds after it.
    public func remaining(after elapsed: TimeInterval) -> Double {
        let t = elapsed - delay
        if t <= 0 { return 1 }
        if t >= action { return 0 }
        let tau = peak * (1 - peak / action) / (1 - 2 * peak / action)
        let a = 2 * tau / action
        let s = 1 / (1 - a + (1 + a) * exp(-action / tau))
        let shape = t * t / (tau * action * (1 - a)) - t / tau - 1
        return 1 - s * (1 - a) * (shape * exp(-t / tau) + 1)
    }

    /// The integral of `remaining` from `a` to `b` seconds after a dose, in seconds.
    func activeTime(from a: TimeInterval, to b: TimeInterval) -> TimeInterval {
        let start = max(0, a), end = min(b, duration)
        guard end > start else { return 0 }
        let steps = max(1, Int(((end - start) / 300).rounded(.up)))
        let width = (end - start) / Double(steps)
        return (0..<steps).reduce(0) { $0 + remaining(after: start + (Double($1) + 0.5) * width) } * width
    }
}

/// Insulin still active at one moment, split by where it came from (`insulin.onboard` v1, ADR 0010).
///
/// An estimate from doses as reported by Loop, with the schedule where it fills the basal. Unlike Loop's
/// own value it counts all basal, not only the difference from the schedule. A part that is not fully
/// known is nil, never zero.
public struct InsulinOnBoard: Sendable, Hashable {
    public static let metricID = "insulin.onboard"
    public static let metricVersion = 1

    public let at: Date
    /// Units left of each kind of bolus. Nil when a bolus has no amount or treatments are not downloaded.
    public let boluses: [BolusKind: Double]?
    /// Units left of all basal. Nil when part of the basal before `at` is unknown.
    public let basal: Double?
    /// Units that would be left if the schedule had run. Nil when the schedule is unknown.
    public let scheduledBasal: Double?
    /// Time without known basal in the time that counts.
    public let unknownBasalTime: TimeInterval

    public func bolus(_ kind: BolusKind) -> Double? { boluses.map { $0[kind] ?? 0 } }
    public var bolusUnits: Double? { boluses.map { $0.values.reduce(0, +) } }
    /// Basal above (+) or below (−) the schedule.
    public var basalDifference: Double? {
        guard let basal, let scheduledBasal else { return nil }
        return basal - scheduledBasal
    }
    public var total: Double? {
        guard let basal, let bolusUnits else { return nil }
        return basal + bolusUnits
    }

    /// `basal` must start at least `curve.duration` before `at`; earlier time counts as unknown.
    /// Doses at exactly `at` are not included.
    public init(at: Date, curve: InsulinActionCurve, basal: BasalReconstruction, inputs: InsulinInputs) {
        self.at = at
        let window = HalfOpenDateInterval(start: at.addingTimeInterval(-curve.duration), end: at)!
        let log = inputs.log

        let isCovered = inputs.covered.map { $0.start <= window.start && $0.end >= window.end } ?? false
        if isCovered, log.unquantifiedBoluses.slice(in: window, by: { $0.at }).isEmpty {
            var left: [BolusKind: Double] = [:]
            for b in log.boluses.slice(in: window, by: { $0.at }) {
                left[b.kind, default: 0] += b.units * curve.remaining(after: at.timeIntervalSince(b.at))
            }
            boluses = left
        } else {
            boluses = nil
        }

        var known: TimeInterval = 0, scheduleKnown: TimeInterval = 0
        var active = 0.0, scheduled = 0.0
        for s in basal.clipped(to: window) {
            let time = curve.activeTime(from: at.timeIntervalSince(s.end), to: at.timeIntervalSince(s.start))
            if let rate = s.rate {
                known += s.duration
                active += rate * time / 3600
            }
            if let rate = s.scheduledRate {
                scheduleKnown += s.duration
                scheduled += rate * time / 3600
            }
        }
        unknownBasalTime = max(0, window.duration - known)
        self.basal = isCovered && window.duration - known < 1 ? active : nil
        scheduledBasal = window.duration - scheduleKnown < 1 ? scheduled : nil
    }
}

extension BasalReconstruction {
    /// The segments inside `window`, cut at its edges.
    func clipped(to window: HalfOpenDateInterval) -> [Segment] {
        var result: [Segment] = []
        var i = SortedSearch.firstIndex(count: segments.count) { segments[$0].end > window.start }
        while i < segments.count, segments[i].start < window.end {
            let s = segments[i]
            result.append(Segment(start: max(s.start, window.start), end: min(s.end, window.end),
                                  source: s.source, rate: s.rate, scheduledRate: s.scheduledRate))
            i += 1
        }
        return result
    }
}

/// Insulin on board just before the bolus for a meal, and that bolus on its own.
public struct PreMealInsulin: Sendable, Hashable {
    /// Manual boluses from 30 minutes before to 15 minutes after the meal are the meal bolus.
    public static let bolusAfterMeal: TimeInterval = 15 * 60
    /// Loop's own value must be at most this old.
    public static let reportedAge: TimeInterval = 15 * 60
    /// How much basal is kept for the chart.
    public static let basalShown: TimeInterval = 6 * 3600

    /// The insulin type the estimate is for.
    public let insulinType: InsulinType
    public let onBoard: InsulinOnBoard
    /// False when there was no manual bolus close to the meal. Then the time is that of the meal.
    public let hasMealBolus: Bool
    /// Units of the meal bolus, 0 when none was logged. Nil when a bolus then has no amount.
    public let mealBolusUnits: Double?
    /// The last value from Loop before that time.
    public let reported: ReportedIOB?
    /// Basal in the 6 hours before, oldest first.
    public let basalBefore: [BasalReconstruction.Segment]

    public var at: Date { onBoard.at }

    /// `reportedIOB` is sorted by upload time.
    init(mealAt: Date, insulinType: InsulinType, basal: BasalReconstruction, inputs: InsulinInputs, reportedIOB: [ReportedIOB]) {
        let near = HalfOpenDateInterval(start: mealAt.addingTimeInterval(-MealEpisode.bolusLead),
                                        end: mealAt.addingTimeInterval(Self.bolusAfterMeal))!
        let mealBoluses = inputs.log.boluses.slice(in: near, by: { $0.at }).filter { $0.kind == .manual }
        let at = mealBoluses.first?.at ?? mealAt
        hasMealBolus = !mealBoluses.isEmpty
        mealBolusUnits = inputs.log.unquantifiedBoluses.slice(in: near, by: { $0.at }).isEmpty
            ? mealBoluses.reduce(0) { $0 + $1.units } : nil
        self.insulinType = insulinType
        onBoard = InsulinOnBoard(at: at, curve: InsulinActionCurve(insulinType), basal: basal, inputs: inputs)

        let recent = HalfOpenDateInterval(start: at.addingTimeInterval(-Self.reportedAge), end: at)!
        reported = reportedIOB.slice(in: recent, by: { $0.uploadedAt }).last { recent.contains($0.at) }
        basalBefore = basal.clipped(to: HalfOpenDateInterval(start: at.addingTimeInterval(-Self.basalShown), end: at)!)
    }
}
