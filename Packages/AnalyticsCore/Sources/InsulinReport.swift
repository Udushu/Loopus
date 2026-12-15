import Domain
import Foundation

/// Amounts and times added up over some span. Known parts only: what is not known is counted as
/// unknown time or as a bolus without an amount, never as zero units.
public struct InsulinTally: Sendable, Hashable {
    public struct Bolus: Sendable, Hashable {
        public var count = 0
        public var units = 0.0
        public var mean: Double? { count > 0 ? units / Double(count) : nil }
    }

    /// Basal from temp basals, as reported by Loop.
    public var basalReported = 0.0
    /// Basal filled from the profile schedule.
    public var basalEstimated = 0.0

    public var tempTime: TimeInterval = 0
    public var suspendedTime: TimeInterval = 0
    public var scheduledTime: TimeInterval = 0
    public var unknownTime: TimeInterval = 0

    /// Scheduled and reconstructed basal over the same time: only where both are known.
    public var matchedScheduled = 0.0
    public var matchedReconstructed = 0.0
    public var matchedTime: TimeInterval = 0

    public var boluses: [BolusKind: Bolus] = [:]
    /// Boluses without a usable amount.
    public var unquantifiedBoluses = 0
    /// Boluses for which Loop reported less than was programmed.
    public var stoppedEarly = 0

    public var carbGrams = 0.0
    public var carbEntries = 0

    public init() {}

    public func bolus(_ kind: BolusKind) -> Bolus { boluses[kind] ?? Bolus() }
    public var bolusUnits: Double { BolusKind.allCases.reduce(0) { $0 + bolus($1).units } }
    public var bolusCount: Int { BolusKind.allCases.reduce(0) { $0 + bolus($1).count } }
    public var basalUnits: Double { basalReported + basalEstimated }
    /// What is known. A total only when the span is complete, otherwise a subtotal.
    public var knownUnits: Double { basalUnits + bolusUnits }

    public var knownBasalTime: TimeInterval { tempTime + suspendedTime + scheduledTime }
    public var time: TimeInterval { knownBasalTime + unknownTime }
    public var hasEvidence: Bool { knownBasalTime > 0 || bolusCount > 0 }
    /// Part of the time with known basal, 0–100. Nil without any time.
    public var basalCoveragePercent: Double? { time > 0 ? knownBasalTime / time * 100 : nil }
    public var basalEstimatedTimePercent: Double? { time > 0 ? scheduledTime / time * 100 : nil }
    /// Reconstructed minus scheduled basal, over time where both are known.
    public var netBasalDeviation: Double? { matchedTime > 0 ? matchedReconstructed - matchedScheduled : nil }

    mutating func add(_ o: InsulinTally) {
        basalReported += o.basalReported
        basalEstimated += o.basalEstimated
        tempTime += o.tempTime
        suspendedTime += o.suspendedTime
        scheduledTime += o.scheduledTime
        unknownTime += o.unknownTime
        matchedScheduled += o.matchedScheduled
        matchedReconstructed += o.matchedReconstructed
        matchedTime += o.matchedTime
        for (kind, b) in o.boluses {
            boluses[kind, default: Bolus()].count += b.count
            boluses[kind, default: Bolus()].units += b.units
        }
        unquantifiedBoluses += o.unquantifiedBoluses
        stoppedEarly += o.stoppedEarly
        carbGrams += o.carbGrams
        carbEntries += o.carbEntries
    }

    mutating func add(_ s: BasalReconstruction.Segment, seconds: TimeInterval) {
        let units = s.rate.map { $0 * seconds / 3600 }
        switch s.source {
        case .temp:
            tempTime += seconds
            basalReported += units ?? 0
        case .suspended:
            suspendedTime += seconds
        case .scheduled:
            scheduledTime += seconds
            basalEstimated += units ?? 0
        case .unknown:
            unknownTime += seconds
        }
        if let units, let scheduled = s.scheduledRate {
            matchedReconstructed += units
            matchedScheduled += scheduled * seconds / 3600
            matchedTime += seconds
        }
    }
}

/// Insulin over whole local days (`insulin.report` v1, ADR 0008). Descriptive and retrospective.
/// Amounts are as reported by Loop or estimated from the schedule; none is confirmed delivery.
public struct InsulinReport: Sendable {
    public static let metricID = "insulin.report"
    public static let metricVersion = 1
    /// A day counts as complete when basal is known for at least this part of it. A reporting rule,
    /// not a clinical cutoff.
    public static let minimumBasalCoveragePercent = 95.0

    /// Why a day shows a subtotal instead of a total.
    public enum Incomplete: Sendable, Hashable {
        /// The day has not ended, or the window covers only part of it.
        case partialDay
        /// Treatments for part of the day are not downloaded.
        case notDownloaded
        case basalUnknown(TimeInterval)
        case bolusAmountUnknown(Int)
    }

    public struct Day: Sendable, Hashable, Identifiable {
        public let interval: HalfOpenDateInterval
        public let tally: InsulinTally
        public let incomplete: [Incomplete]
        /// Body weight in effect that day, when entered.
        public let kilograms: Double?

        public var id: Date { interval.start }
        public var isComplete: Bool { incomplete.isEmpty }
        /// The day's total, or nil when the day is not complete.
        public var total: Double? { isComplete ? tally.knownUnits : nil }
        /// The known part, or nil when nothing is known.
        public var knownSubtotal: Double? { tally.hasEvidence ? tally.knownUnits : nil }
        public var unitsPerKilogram: Double? {
            guard let total, let kilograms else { return nil }
            return total / kilograms
        }
    }

    /// Averages for one local clock hour. Only whole hours with fully known basal and boluses count.
    public struct Hour: Sendable, Hashable, Identifiable {
        public let hour: Int
        public let hoursCounted: Int
        public let basal: Double?
        public let bolus: Double?
        /// The profile's scheduled basal in the same hours. Nil when it is not known for all of them.
        public let scheduledBasal: Double?
        public var id: Int { hour }
        public var total: Double? {
            guard let basal, let bolus else { return nil }
            return basal + bolus
        }
    }

    public let interval: HalfOpenDateInterval
    /// Oldest first.
    public let days: [Day]
    /// Known amounts over the whole window, complete days or not.
    public let period: InsulinTally
    /// Amounts over complete days only, the base of every daily average.
    public let completeDays: InsulinTally
    public let completeDayCount: Int
    /// 24 entries, by local hour.
    public let hours: [Hour]

    public init(inputs: InsulinInputs, interval: HalfOpenDateInterval, calendar: Calendar, weights: [WeightEntry] = []) {
        self.interval = interval
        let basal = BasalReconstruction(inputs: inputs, interval: interval)
        let localDays = ReportWindow.localDays(in: interval, calendar: calendar)

        // One cell per local clock hour of each day. Days and hours are both sums of cells.
        struct Cell {
            let day: Int
            let hour: Int
            let interval: HalfOpenDateInterval
            var tally = InsulinTally()
        }
        var cells: [Cell] = []
        for (d, day) in localDays.enumerated() {
            var t = day.start
            while t < day.end {
                var next = calendar.dateInterval(of: .hour, for: t)?.end ?? t.addingTimeInterval(3600)
                if next <= t { next = t.addingTimeInterval(3600) }
                let end = min(next, day.end)
                cells.append(Cell(day: d, hour: calendar.component(.hour, from: t), interval: HalfOpenDateInterval(start: t, end: end)!))
                t = end
            }
        }

        var c = 0
        for s in basal.segments {
            while c < cells.count, cells[c].interval.end <= s.start { c += 1 }
            var k = c
            while k < cells.count, cells[k].interval.start < s.end {
                let seconds = min(s.end, cells[k].interval.end).timeIntervalSince(max(s.start, cells[k].interval.start))
                if seconds > 0 { cells[k].tally.add(s, seconds: seconds) }
                k += 1
            }
        }

        /// The cell that holds `date`; an event exactly at an end belongs to the next cell (T02).
        func cellIndex(_ date: Date) -> Int? {
            guard interval.contains(date) else { return nil }
            var low = 0, high = cells.count - 1
            while low <= high {
                let mid = (low + high) / 2
                if cells[mid].interval.contains(date) { return mid }
                if date < cells[mid].interval.start { high = mid - 1 } else { low = mid + 1 }
            }
            return nil
        }
        for b in inputs.log.boluses {
            guard let i = cellIndex(b.at) else { continue }
            cells[i].tally.boluses[b.kind, default: InsulinTally.Bolus()].count += 1
            cells[i].tally.boluses[b.kind, default: InsulinTally.Bolus()].units += b.units
            if b.stoppedEarly { cells[i].tally.stoppedEarly += 1 }
        }
        for b in inputs.log.unquantifiedBoluses {
            if let i = cellIndex(b.at) { cells[i].tally.unquantifiedBoluses += 1 }
        }
        for carb in inputs.log.carbs {
            guard let i = cellIndex(carb.at) else { continue }
            cells[i].tally.carbGrams += carb.grams
            cells[i].tally.carbEntries += 1
        }

        var dayTallies = [InsulinTally](repeating: InsulinTally(), count: localDays.count)
        for cell in cells { dayTallies[cell.day].add(cell.tally) }

        var days: [Day] = []
        var period = InsulinTally(), complete = InsulinTally()
        var completeCount = 0
        for (day, tally) in zip(localDays, dayTallies) {
            var reasons: [Incomplete] = []
            let fullStart = calendar.startOfDay(for: day.start)
            let fullEnd = calendar.date(byAdding: .day, value: 1, to: fullStart) ?? fullStart.addingTimeInterval(86_400)
            if day.start > fullStart || day.end < fullEnd { reasons.append(.partialDay) }
            if let covered = inputs.covered, covered.start <= day.start, covered.end >= day.end {} else { reasons.append(.notDownloaded) }
            if (tally.basalCoveragePercent ?? 0) < Self.minimumBasalCoveragePercent { reasons.append(.basalUnknown(tally.unknownTime)) }
            if tally.unquantifiedBoluses > 0 { reasons.append(.bolusAmountUnknown(tally.unquantifiedBoluses)) }
            let result = Day(interval: day, tally: tally, incomplete: reasons, kilograms: WeightEntry.kilograms(on: day, in: weights))
            days.append(result)
            period.add(tally)
            if result.isComplete {
                complete.add(tally)
                completeCount += 1
            }
        }
        self.days = days
        self.period = period
        completeDays = complete
        completeDayCount = completeCount

        hours = (0..<24).map { hour in
            var tally = InsulinTally()
            var count = 0
            for cell in cells where cell.hour == hour {
                guard cell.interval.duration >= 3599, cell.tally.unknownTime == 0, cell.tally.unquantifiedBoluses == 0,
                      let covered = inputs.covered, covered.start <= cell.interval.start, covered.end >= cell.interval.end else { continue }
                tally.add(cell.tally)
                count += 1
            }
            let n = Double(count)
            return Hour(hour: hour, hoursCounted: count, basal: count > 0 ? tally.basalUnits / n : nil,
                        bolus: count > 0 ? tally.bolusUnits / n : nil,
                        scheduledBasal: count > 0 && tally.matchedTime >= tally.time - 1 ? tally.matchedScheduled / n : nil)
        }
    }

    // MARK: Averages over complete days. Nil without a complete day.

    private func perDay(_ value: Double) -> Double? { completeDayCount > 0 ? value / Double(completeDayCount) : nil }
    private func share(_ value: Double) -> Double? { completeDays.knownUnits > 0 ? value / completeDays.knownUnits * 100 : nil }

    public var averageTotal: Double? { perDay(completeDays.knownUnits) }
    public var averageBasal: Double? { perDay(completeDays.basalUnits) }
    public var averageBolus: Double? { perDay(completeDays.bolusUnits) }
    public var basalSharePercent: Double? { share(completeDays.basalUnits) }
    public var bolusSharePercent: Double? { share(completeDays.bolusUnits) }
    public func averageBolus(_ kind: BolusKind) -> Double? { perDay(completeDays.bolus(kind).units) }
    public var averageCarbs: Double? { perDay(completeDays.carbGrams) }

    /// Mean units per kg per day over complete days that have a weight.
    public var averageUnitsPerKilogram: Double? {
        let values = days.compactMap(\.unitsPerKilogram)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    public var daysWithWeight: Int { days.filter { $0.unitsPerKilogram != nil }.count }
    /// Boluses for which an amount is known, 0–100. Not a measure of delivery, and records that were
    /// never uploaded cannot be seen. Nil without boluses.
    public var bolusAmountPercent: Double? {
        let all = period.bolusCount + period.unquantifiedBoluses
        return all > 0 ? Double(period.bolusCount) / Double(all) * 100 : nil
    }
}

extension ReportWindow {
    /// The last `count` local days, today included, cut at `now`.
    public static func wholeDays(_ count: Int, now: Date, calendar: Calendar) -> HalfOpenDateInterval {
        let first = calendar.date(byAdding: .day, value: 1 - max(1, count), to: now) ?? now
        return days(from: first, through: now, now: now, calendar: calendar) ?? last(count, now: now, calendar: calendar)
    }
}
