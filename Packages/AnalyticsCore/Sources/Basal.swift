import Domain
import Foundation

/// Basal and Loop-target views of Loop's uploads (ADR 0006, PR C). Descriptive only: rates are as
/// set by Loop or scheduled in the uploaded profile. Nothing here is delivered insulin, a total or
/// a recommendation.
public enum BasalTimeline {
    /// A time span with a rate in U/h.
    public struct Step: Sendable, Hashable {
        public let start: Date
        public let end: Date
        public let rate: Double

        public init(start: Date, end: Date, rate: Double) {
            self.start = start
            self.end = end
            self.rate = rate
        }
    }

    /// A span when the pump reported it was suspended.
    public struct Suspension: Sendable, Hashable {
        public let start: Date
        /// Nil while still suspended.
        public let end: Date?
        /// False when no end was reported and `end` is only the next sign that the pump was running
        /// again. How long the pump was suspended is then unknown.
        public let endIsReported: Bool

        public init(start: Date, end: Date?, endIsReported: Bool = true) {
            self.start = start
            self.end = end
            self.endIsReported = endIsReported
        }
    }

    /// What basal looks like at one moment. Priority: suspended, then a running temp basal,
    /// then the profile schedule.
    public enum State: Sendable, Hashable {
        case suspended(since: Date)
        case temp(rate: Double, start: Date, endsAt: Date, scheduled: Double?)
        case scheduled(rate: Double, profileName: String)
        case unknown
    }

    /// Suspensions, oldest first and not overlapping. They come from Loop's suspend records (a zero
    /// temp basal with the reason "suspend" and a duration) and from suspend and resume events.
    /// A suspension ends at its reported end or a resume. Without either, the next temp basal, bolus
    /// or suspend shows the pump was running again (`endIsReported` is false), and with none of those
    /// it runs on.
    public static func suspensions(_ log: TreatmentLog) -> [Suspension] {
        var starts: [(at: Date, reportedEnd: Date?)] = log.pumpEvents.filter { $0.kind == .suspend }.map { (at: $0.at, reportedEnd: nil) }
        for t in log.tempBasals where t.isSuspend {
            starts.append((at: t.start, reportedEnd: t.durationMinutes > 0 ? t.plannedEnd : nil))
        }
        guard !starts.isEmpty else { return [] }
        // At equal times the one with a reported end comes first and the other is skipped.
        starts.sort { a, b in
            a.at != b.at ? a.at < b.at : (a.reportedEnd ?? .distantPast) > (b.reportedEnd ?? .distantPast)
        }
        let resumes = log.pumpEvents.filter { $0.kind == .resume }.map(\.at)
        let temps = log.tempBasals.filter { !$0.isSuspend }.map(\.start)
        let boluses = log.boluses.map(\.at)
        let suspends = starts.map(\.at)
        func next(_ times: [Date], after date: Date) -> Date? { times.first { $0 > date } }

        var result: [Suspension] = []
        for s in starts {
            if let last = result.last, last.start == s.at || (last.end ?? .distantFuture) > s.at { continue }
            let reported = [s.reportedEnd, next(resumes, after: s.at)].compactMap { $0 }.min()
            let running = next(temps, after: s.at)
            if let reported {
                // A temp basal that starts before the reported end means the pump ran again already.
                result.append(Suspension(start: s.at, end: min(reported, running ?? reported)))
            } else {
                let sign = [running, next(boluses, after: s.at), next(suspends, after: s.at)].compactMap { $0 }.min()
                result.append(Suspension(start: s.at, end: sign, endIsReported: false))
            }
        }
        return result
    }

    /// Temp basals with the time each one ran: until its planned end, the next temp basal or a suspend.
    static func runs(_ log: TreatmentLog) -> [(record: TempBasalRecord, end: Date)] {
        let temps = log.tempBasals
        let suspendStarts = suspensions(log).map(\.start)
        var s = 0
        var result: [(record: TempBasalRecord, end: Date)] = []
        result.reserveCapacity(temps.count)
        for (i, t) in temps.enumerated() where !t.isSuspend {
            var end = t.plannedEnd
            if i + 1 < temps.count { end = min(end, temps[i + 1].start) }
            while s < suspendStarts.count, suspendStarts[s] <= t.start { s += 1 }
            if s < suspendStarts.count { end = min(end, suspendStarts[s]) }
            if end > t.start { result.append((record: t, end: end)) }
        }
        return result
    }

    /// Temp basals as they ran: each ends at the earliest of its planned end, the next temp basal's
    /// start, and a suspend. A zero-duration temp basal (a cancel) only ends the one before.
    /// Clipped to `[from, to)`.
    public static func tempSteps(_ log: TreatmentLog, from: Date, to: Date) -> [Step] {
        var steps: [Step] = []
        for run in runs(log) {
            let start = max(run.record.start, from)
            let end = min(run.end, to)
            if end > start { steps.append(Step(start: start, end: end, rate: run.record.rate)) }
        }
        return steps
    }

    /// The profile's scheduled basal as steps over `[from, to)`, in the profile's time zone.
    public static func scheduledSteps(_ profile: TherapyProfile?, from: Date, to: Date) -> [Step] {
        guard let profile, !profile.basal.isEmpty, to > from else { return [] }
        var steps: [Step] = []
        var t = from
        while t < to, steps.count < 500 {
            guard let rate = profile.scheduledBasal(at: t) else { break }
            let next = min(profile.nextBasalChange(after: t) ?? to, to)
            guard next > t else { break }
            if let last = steps.last, last.rate == rate, last.end == t {
                steps[steps.count - 1] = Step(start: last.start, end: next, rate: rate)
            } else {
                steps.append(Step(start: t, end: next, rate: rate))
            }
            t = next
        }
        return steps
    }

    public static func state(at now: Date, log: TreatmentLog, profile: TherapyProfile?) -> State {
        if let s = suspensions(log).last(where: { $0.start <= now && ($0.end.map { now < $0 } ?? true) }) {
            return .suspended(since: s.start)
        }
        let scheduled = profile?.scheduledBasal(at: now)
        let window = now.addingTimeInterval(-24 * 3600)
        if let running = tempSteps(log, from: window, to: now.addingTimeInterval(1)).last(where: { $0.start <= now && now < $0.end }) {
            // The full planned end, not the clipped one.
            let planned = tempSteps(log, from: window, to: .distantFuture).first { $0.start == running.start }?.end ?? running.end
            return .temp(rate: running.rate, start: running.start, endsAt: planned, scheduled: scheduled)
        }
        if let profile, let scheduled {
            return .scheduled(rate: scheduled, profileName: profile.name)
        }
        return .unknown
    }
}

/// The correction range Loop works toward: an active override's range, else the profile's.
public enum LoopTarget: Sendable, Hashable {
    /// `range` is nil when the override did not report one; `endsAt` is nil when indefinite.
    case override(name: String?, range: TargetRange?, endsAt: Date?, scheduled: TargetRange?)
    case profile(TargetRange, profileName: String)
    case unknown

    public static func at(_ now: Date, log: TreatmentLog, profile: TherapyProfile?) -> LoopTarget {
        let scheduled = profile?.target(at: now)
        // The latest override that started is the one that counts; a later one replaces it.
        if let o = log.overrides.last(where: { $0.start <= now }), o.isActive(at: now) {
            let range: TargetRange? = if let low = o.targetLow, let high = o.targetHigh { TargetRange(low: low, high: high) } else { nil }
            return .override(name: o.name, range: range, endsAt: o.end, scheduled: scheduled)
        }
        if let profile, let scheduled { return .profile(scheduled, profileName: profile.name) }
        return .unknown
    }
}
