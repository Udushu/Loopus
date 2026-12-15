import Domain
import Foundation

/// Everything the insulin report reads. Events may start before the window, so a dose that runs into
/// it is seen. IOB, recommendations and Loop's enacted values are left out on purpose: they are not
/// deliveries (spec §6.2).
public struct InsulinInputs: Sendable {
    public var log: TreatmentLog
    public var profiles: ProfileHistory
    public var activity: [LoopActivity]
    /// The time for which treatments were downloaded. Nil when none were. Outside it nothing is known.
    public var covered: HalfOpenDateInterval?

    public init(log: TreatmentLog, profiles: ProfileHistory, activity: [LoopActivity], covered: HalfOpenDateInterval?) {
        self.log = log
        self.profiles = profiles
        self.activity = activity
        self.covered = covered
    }
}

/// Basal insulin over a window as touching, non-overlapping segments (`insulin.basal` v1, ADR 0008).
///
/// First match wins: a reported suspension (zero), a temp basal reported by Loop, the profile's
/// schedule where Loop was seen uploading (an estimate), else unknown. Unknown is never zero.
public struct BasalReconstruction: Sendable {
    public static let metricID = "insulin.basal"
    public static let metricVersion = 1
    /// The schedule fills the time between two signs of Loop activity at most this far apart.
    public static let maxActivityGap: TimeInterval = 30 * 60
    /// How far before a window events are read, so doses running at its start are included.
    public static let lookback: TimeInterval = 48 * 3600
    /// Allowed excess of a reported amount over rate × time (two 0.05 U pulses).
    static let amountTolerance = 0.1
    /// A record cut by less than this still counts as run to its end (upload times are rounded).
    static let cutTolerance: TimeInterval = 5

    public enum Source: Sendable, Hashable {
        case suspended
        /// A temp basal as reported by Loop.
        case temp
        /// Filled from the profile schedule: an estimate.
        case scheduled
        case unknown
    }

    public struct Segment: Sendable, Hashable {
        public let start: Date
        public let end: Date
        public let source: Source
        /// Units per hour, or nil when unknown.
        public let rate: Double?
        /// The profile's rate at this time, as the separate comparator. Nil without a profile.
        public let scheduledRate: Double?

        public var duration: TimeInterval { end.timeIntervalSince(start) }
        public var units: Double? { rate.map { $0 * duration / 3600 } }
    }

    public let interval: HalfOpenDateInterval
    public let segments: [Segment]

    public init(inputs: InsulinInputs, interval: HalfOpenDateInterval) {
        self.interval = interval
        let reported = Self.reportedBlocks(inputs.log)
        let schedule = Self.scheduleSteps(inputs.profiles, in: interval)
        let supported = Self.supportedSpans(inputs, in: interval)

        // Every moment at which something may change, then one classification per piece.
        var cuts: [Date] = [interval.start, interval.end]
        func add(_ start: Date, _ end: Date) {
            for d in [start, end] where d > interval.start && d < interval.end { cuts.append(d) }
        }
        for b in reported { add(b.start, b.end) }
        for s in schedule { add(s.start, s.end) }
        for s in supported { add(s.start, s.end) }
        cuts.sort()

        var out: [Segment] = []
        var b = 0, s = 0, p = 0
        for (start, end) in zip(cuts, cuts.dropFirst()) where end > start {
            while b < reported.count, reported[b].end <= start { b += 1 }
            while s < schedule.count, schedule[s].end <= start { s += 1 }
            while p < supported.count, supported[p].end <= start { p += 1 }
            let scheduledRate = s < schedule.count && schedule[s].start <= start ? schedule[s].rate : nil
            let source: Source
            let rate: Double?
            if b < reported.count, reported[b].start <= start {
                source = reported[b].source
                rate = reported[b].rate
            } else if p < supported.count, supported[p].start <= start, let scheduledRate {
                source = .scheduled
                rate = scheduledRate
            } else {
                source = .unknown
                rate = nil
            }
            if let last = out.last, last.end == start, last.source == source, last.rate == rate, last.scheduledRate == scheduledRate {
                out[out.count - 1] = Segment(start: last.start, end: end, source: source, rate: rate, scheduledRate: scheduledRate)
            } else {
                out.append(Segment(start: start, end: end, source: source, rate: rate, scheduledRate: scheduledRate))
            }
        }
        segments = out
    }

    // MARK: Parts

    struct Block {
        var start: Date
        let end: Date
        let source: Source
        let rate: Double?
    }

    /// Temp basals and suspensions, oldest first, never overlapping.
    static func reportedBlocks(_ log: TreatmentLog) -> [Block] {
        var blocks: [Block] = BasalTimeline.suspensions(log).map { s in
            s.endIsReported && s.end != nil
                ? Block(start: s.start, end: s.end!, source: .suspended, rate: 0)
                : Block(start: s.start, end: s.end ?? .distantFuture, source: .unknown, rate: nil)
        }
        for run in BasalTimeline.runs(log) {
            blocks.append(Block(start: run.record.start, end: run.end, source: .temp, rate: effectiveRate(run.record, end: run.end)))
        }
        // Suspensions were added first, so at equal times they win.
        let ordered = blocks.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        var result: [Block] = []
        var cursor = Date.distantPast
        for var block in ordered {
            block.start = max(block.start, cursor)
            guard block.end > block.start else { continue }
            result.append(block)
            cursor = block.end
        }
        return result
    }

    /// The reported amount spread over the record, when the record ran to its end and the amount is
    /// possible at its rate. Otherwise the rate as set.
    static func effectiveRate(_ t: TempBasalRecord, end: Date) -> Double {
        let hours = t.durationMinutes / 60
        guard let amount = t.amount, hours > 0,
              t.plannedEnd.timeIntervalSince(end) <= cutTolerance,
              amount >= 0, amount <= t.rate * hours + amountTolerance else { return t.rate }
        return amount / hours
    }

    /// The scheduled basal over `interval`, using the profile version in effect at each time.
    static func scheduleSteps(_ profiles: ProfileHistory, in interval: HalfOpenDateInterval) -> [BasalTimeline.Step] {
        var steps: [BasalTimeline.Step] = []
        for span in profiles.spans(in: interval) {
            // In chunks, because `scheduledSteps` limits the number of steps per call.
            var t = span.interval.start
            while t < span.interval.end {
                let next = min(t.addingTimeInterval(86_400), span.interval.end)
                steps += BasalTimeline.scheduledSteps(span.profile, from: t, to: next)
                t = next
            }
        }
        return steps
    }

    /// The time between neighbouring signs of Loop activity that are close enough, with the pump not
    /// reported as suspended, inside the downloaded range. Joined where they touch.
    static func supportedSpans(_ inputs: InsulinInputs, in interval: HalfOpenDateInterval) -> [HalfOpenDateInterval] {
        guard let limit = inputs.covered?.intersection(interval) else { return [] }
        var signs = inputs.activity
        signs += inputs.log.boluses.map { LoopActivity(at: $0.at) }
        signs += inputs.log.tempBasals.map { LoopActivity(at: $0.start) }
        // At equal times a suspended pump comes last, and stays next to the following sign.
        signs.sort { $0.at != $1.at ? $0.at < $1.at : (!$0.isSuspended && $1.isSuspended) }
        var spans: [HalfOpenDateInterval] = []
        for (a, b) in zip(signs, signs.dropFirst()) {
            guard !a.isSuspended, !b.isSuspended, b.at > a.at, b.at.timeIntervalSince(a.at) <= maxActivityGap,
                  let part = HalfOpenDateInterval(start: a.at, end: b.at)?.intersection(limit) else { continue }
            if let last = spans.last, last.end == part.start {
                spans[spans.count - 1] = HalfOpenDateInterval(start: last.start, end: part.end)!
            } else {
                spans.append(part)
            }
        }
        return spans
    }
}
