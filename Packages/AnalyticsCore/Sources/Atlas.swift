import Domain
import Foundation

/// What Atlas keeps of one whole local day (ADR 0014). Missing values stay nil, never zero.
public struct AtlasDay: Sendable, Identifiable {
    /// 00:00 to 06:00 of the next day.
    public struct Night: Sendable, Hashable {
        public let lowestMgdL: Double
        /// At least 15 minutes in a row below 70 mg/dL (`glucose.episodes`).
        public let wasLow: Bool
    }

    public let interval: HalfOpenDateInterval
    public let isWeekend: Bool
    /// Mean glucose of each half hour by the clock. Nil when less than half of it was observed.
    public let glucoseMgdL: [Double?]
    /// The same for the night after.
    public let nightAfterMgdL: [Double?]
    public let meanMgdL: Double
    /// Observed time from 70 to 180 mg/dL.
    public let inRangePercent: Double
    /// Grams logged up to the end of each clock hour. Nil when nothing was logged: it may be missing.
    public let carbsByHour: [Double]?
    /// Units above the scheduled basal up to the end of each clock hour. Nil when basal is known for less
    /// than 90% of the day or a bolus has no amount.
    public let insulinByHour: [Double]?
    /// Nil when the night is not over or has less than 70% coverage.
    public let nightAfter: Night?
    public var id: Date { interval.start }
}

/// A day with its place on the map and the days most like it.
public struct AtlasEntry: Sendable, Identifiable {
    public struct Match: Sendable, Hashable, Identifiable {
        /// The start of the other day.
        public let id: Date
        /// How far apart glucose was on average, reading each half hour against the closest within an hour.
        public let glucoseDifferenceMgdL: Double
    }

    public let day: AtlasDay
    /// Nil without a map.
    public let position: AtlasPoint?
    /// Most alike first. Empty with too few days.
    public let closest: [Match]
    /// Even the closest day is clearly less alike than usual.
    public let isUnlikeOthers: Bool
    public var id: Date { day.id }
}

/// Days compared with each other (`analysis.atlas` v1, ADR 0014). It describes which days were alike. It does
/// not say why, and it predicts nothing.
public struct AtlasReport: Sendable {
    public static let metricID = "analysis.atlas"
    public static let metricVersion = 1
    public static let slotMinutes = 30
    public static let slotCount = 48
    public static let nightSlotCount = 12
    /// Half hours that a pattern may be earlier or later and still count as the same: one hour.
    public static let maximumShift = 2
    public static let minimumCoveragePercent = GlucoseReport.lowCoveragePercent
    public static let minimumKnownShare = 0.9
    public static let minimumDaysForClosest = 14
    public static let minimumDaysForMap = 28
    public static let closestCount = 3
    public static let glucoseWeight = 0.6
    public static let insulinWeight = 0.2
    public static let carbsWeight = 0.2

    /// Whole days with enough readings, oldest first.
    public let entries: [AtlasEntry]
    /// Whole days since the first reading that have too few readings.
    public let leftOutCount: Int
    /// Nil with fewer than `minimumDaysForMap` days.
    public let map: AtlasMap?

    /// `interval` ends now. Today is never used: it is not over. `timeline` and `basal` must cover it.
    public init(timeline: GlucoseTimeline, basal: BasalReconstruction, inputs: InsulinInputs,
                interval: HalfOpenDateInterval, calendar: Calendar) {
        var days: [AtlasDay] = []
        var leftOut = 0
        for part in ReportWindow.localDays(in: interval, calendar: calendar) {
            guard calendar.startOfDay(for: part.start) == part.start,
                  let next = calendar.date(byAdding: .day, value: 1, to: part.start), next == part.end else { continue }
            if let day = Self.day(part, timeline: timeline, basal: basal, inputs: inputs, now: interval.end, calendar: calendar) {
                days.append(day)
            } else if let first = timeline.pieces.first, first.start < part.end {
                leftOut += 1
            }
        }
        leftOutCount = leftOut

        let glucose = Self.matrix(days) { Self.glucoseDifference($0.glucoseMgdL, $1.glucoseMgdL) }
        let insulin = Self.matrix(days) { Self.meanDifference($0.insulinByHour, $1.insulinByHour) }
        let carbs = Self.matrix(days) { Self.meanDifference($0.carbsByHour, $1.carbsByHour) }
        let distance = Self.combined([(values: glucose, weight: Self.glucoseWeight), (values: insulin, weight: Self.insulinWeight),
                                      (values: carbs, weight: Self.carbsWeight)])

        let count = days.count
        let layout = count >= Self.minimumDaysForMap ? AtlasMap(distances: distance, orientation: days.map { $0.meanMgdL }) : nil
        map = layout

        var order: [[Int]] = []
        var nearest: [Double] = []
        if count >= Self.minimumDaysForClosest {
            for i in 0..<count {
                let row = distance[i]
                // Equally alike: the later day first.
                let sorted = (0..<count).filter { $0 != i }.sorted { (row[$0], -$0) < (row[$1], -$1) }
                order.append(Array(sorted.prefix(Self.closestCount)))
                nearest.append(row[sorted[0]])
            }
        }
        let limit = Self.limit(nearest)
        var result: [AtlasEntry] = []
        for (i, day) in days.enumerated() {
            var closest: [AtlasEntry.Match] = []
            var isUnlikeOthers = false
            if !order.isEmpty {
                closest = order[i].map { AtlasEntry.Match(id: days[$0].id, glucoseDifferenceMgdL: glucose[i][$0] ?? 0) }
                if let limit { isUnlikeOthers = nearest[i] > limit }
            }
            result.append(AtlasEntry(day: day, position: layout?.points[i], closest: closest, isUnlikeOthers: isUnlikeOthers))
        }
        entries = result
    }

    // MARK: One day

    static func day(_ part: HalfOpenDateInterval, timeline: GlucoseTimeline, basal: BasalReconstruction, inputs: InsulinInputs,
                    now: Date, calendar: Calendar) -> AtlasDay? {
        let pieces = timeline.pieces(in: part)
        let observed = pieces.reduce(0.0) { $0 + $1.duration }
        guard part.duration > 0, observed / part.duration * 100 >= minimumCoveragePercent else { return nil }
        let inRange = pieces.reduce(0.0) { $0 + $1.time(in: GlucoseBand.inRange) }

        var night: AtlasDay.Night?
        var nightSlots = [Double?](repeating: nil, count: nightSlotCount)
        if let end = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: part.end),
           let after = HalfOpenDateInterval(start: part.end, end: end), after.duration > 0 {
            let nightPieces = timeline.pieces(in: after)
            nightSlots = Array(slots(after, timeline: timeline, calendar: calendar).prefix(nightSlotCount))
            let seen = nightPieces.reduce(0.0) { $0 + $1.duration }
            if end <= now, seen / after.duration * 100 >= minimumCoveragePercent,
               let lowest = nightPieces.map({ min($0.startMgdL, $0.endMgdL) }).min() {
                night = AtlasDay.Night(lowestMgdL: lowest, wasLow: !GlucoseEpisode.find(.low, in: nightPieces).isEmpty)
            }
        }

        let weekday = calendar.component(.weekday, from: part.start)
        return AtlasDay(interval: part, isWeekend: weekday == 1 || weekday == 7,
                        glucoseMgdL: slots(part, timeline: timeline, calendar: calendar), nightAfterMgdL: nightSlots,
                        meanMgdL: pieces.reduce(0.0) { $0 + $1.firstMoment } / observed, inRangePercent: inRange / observed * 100,
                        carbsByHour: carbs(part, log: inputs.log, calendar: calendar),
                        insulinByHour: insulin(part, basal: basal, log: inputs.log, calendar: calendar), nightAfter: night)
    }

    /// Mean glucose by clock half hour. A clock time that a day skips stays nil, one that it repeats is averaged.
    static func slots(_ part: HalfOpenDateInterval, timeline: GlucoseTimeline, calendar: Calendar) -> [Double?] {
        let length = Double(slotMinutes) * 60
        var moment = [Double](repeating: 0, count: slotCount)
        var seen = [Double](repeating: 0, count: slotCount)
        var start = part.start
        while start < part.end, let step = HalfOpenDateInterval(start: start, end: min(start.addingTimeInterval(length), part.end)) {
            let clock = calendar.dateComponents([.hour, .minute], from: start)
            let slot = ((clock.hour ?? 0) * 60 + (clock.minute ?? 0)) / slotMinutes
            for p in timeline.pieces(in: step) {
                moment[slot] += p.firstMoment
                seen[slot] += p.duration
            }
            start = step.end
        }
        var result: [Double?] = []
        for slot in 0..<slotCount { result.append(seen[slot] >= length / 2 ? moment[slot] / seen[slot] : nil) }
        return result
    }

    static func carbs(_ part: HalfOpenDateInterval, log: TreatmentLog, calendar: Calendar) -> [Double]? {
        let entries = log.carbs.slice(in: part, by: { $0.at })
        guard !entries.isEmpty else { return nil }
        var hours = [Double](repeating: 0, count: 24)
        for c in entries { hours[calendar.component(.hour, from: c.at)] += c.grams }
        return runningSum(hours)
    }

    static func insulin(_ part: HalfOpenDateInterval, basal: BasalReconstruction, log: TreatmentLog, calendar: Calendar) -> [Double]? {
        let whole = InsulinTally(basal: basal, log: log, parts: [part])
        guard whole.unquantifiedBoluses == 0, whole.matchedTime >= part.duration * minimumKnownShare else { return nil }
        var hours = [Double](repeating: 0, count: 24)
        var start = part.start
        while start < part.end, let step = HalfOpenDateInterval(start: start, end: min(start.addingTimeInterval(3600), part.end)) {
            let t = InsulinTally(basal: basal, log: log, parts: [step])
            hours[calendar.component(.hour, from: start)] += t.matchedReconstructed - t.matchedScheduled + t.bolusUnits
            start = step.end
        }
        return runningSum(hours)
    }

    private static func runningSum(_ values: [Double]) -> [Double] {
        var sum = 0.0
        var result: [Double] = []
        for value in values {
            sum += value
            result.append(sum)
        }
        return result
    }

    // MARK: Differences

    /// The mean over the half hours of both days of the difference to the closest value of the other day at most
    /// an hour away. Symmetric. Nil when nothing can be compared.
    ///
    /// A half hour counts only when the other day is known for the whole hour around it. At the edge of a gap the
    /// closest known value is too far away in time, and days would differ only because of their gaps.
    static func glucoseDifference(_ a: [Double?], _ b: [Double?]) -> Double? {
        func oneWay(_ x: [Double?], _ y: [Double?], needsAll: Bool) -> Double? {
            var sum = 0.0
            var count = 0
            for i in x.indices {
                guard let value = x[i] else { continue }
                var best = Double.infinity
                let around = y[max(0, i - maximumShift)...min(y.count - 1, i + maximumShift)]
                if needsAll, around.contains(where: { $0 == nil }) { continue }
                for other in around {
                    if let other { best = min(best, abs(value - other)) }
                }
                if best < .infinity {
                    sum += best
                    count += 1
                }
            }
            return count > 0 ? sum / Double(count) : nil
        }
        // Many short gaps can leave no such half hour. Then the known values around it have to do.
        guard let there = oneWay(a, b, needsAll: true) ?? oneWay(a, b, needsAll: false),
              let back = oneWay(b, a, needsAll: true) ?? oneWay(b, a, needsAll: false) else { return nil }
        return (there + back) / 2
    }

    /// The mean difference of two running sums, so both the amount and the time count.
    static func meanDifference(_ a: [Double]?, _ b: [Double]?) -> Double? {
        guard let a, let b, !a.isEmpty, a.count == b.count else { return nil }
        var sum = 0.0
        for i in a.indices { sum += abs(a[i] - b[i]) }
        return sum / Double(a.count)
    }

    static func matrix(_ days: [AtlasDay], _ difference: (AtlasDay, AtlasDay) -> Double?) -> [[Double?]] {
        let empty = [Double?](repeating: 0, count: days.count)
        var result = [[Double?]](repeating: empty, count: days.count)
        for i in days.indices {
            for j in days.indices where j > i {
                let d = difference(days[i], days[j])
                result[i][j] = d
                result[j][i] = d
            }
        }
        return result
    }

    /// Each part is divided by its median over all pairs, so mg/dL, units and grams can be added. A part that is
    /// unknown for a pair is left out of that pair, and the weights of the others grow.
    static func combined(_ parts: [(values: [[Double?]], weight: Double)]) -> [[Double]] {
        let count = parts.first?.values.count ?? 0
        var sums = [[Double]](repeating: [Double](repeating: 0, count: count), count: count)
        var weights = sums
        for part in parts {
            var all: [Double] = []
            for i in 0..<count {
                for j in 0..<count where j > i {
                    if let v = part.values[i][j] { all.append(v) }
                }
            }
            guard let middle = SiteReport.median(all), middle > 0 else { continue }
            for i in 0..<count {
                for j in 0..<count where j != i {
                    guard let v = part.values[i][j] else { continue }
                    sums[i][j] += v / middle * part.weight
                    weights[i][j] += part.weight
                }
            }
        }
        for i in 0..<count {
            for j in 0..<count where weights[i][j] > 0 { sums[i][j] /= weights[i][j] }
        }
        return sums
    }

    /// Above this a day is unlike the others: the median distance to the closest day plus twice the typical spread,
    /// and at least one and a half times the median.
    static func limit(_ nearest: [Double]) -> Double? {
        guard let middle = SiteReport.median(nearest) else { return nil }
        let spread = SiteReport.median(nearest.map { abs($0 - middle) }) ?? 0
        return max(middle * 1.5, middle + 2 * 1.4826 * spread)
    }
}
