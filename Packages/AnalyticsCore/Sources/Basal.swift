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

        public init(start: Date, end: Date?) {
            self.start = start
            self.end = end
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

    /// Suspensions from suspend and resume events. A suspend without a later resume runs on.
    public static func suspensions(_ log: TreatmentLog) -> [Suspension] {
        var result: [Suspension] = []
        var open: Date?
        for event in log.pumpEvents {
            switch event.kind {
            case .suspend:
                if open == nil { open = event.at }
            case .resume:
                if let s = open {
                    result.append(Suspension(start: s, end: event.at))
                    open = nil
                }
            }
        }
        if let s = open { result.append(Suspension(start: s, end: nil)) }
        return result
    }

    /// Temp basals as they ran: each ends at the earliest of its planned end, the next temp basal's
    /// start, and a suspend. A zero-duration temp basal (a cancel) only ends the one before.
    /// Clipped to `[from, to)`.
    public static func tempSteps(_ log: TreatmentLog, from: Date, to: Date) -> [Step] {
        let temps = log.tempBasals
        let suspendStarts = suspensions(log).map(\.start)
        var steps: [Step] = []
        for (i, t) in temps.enumerated() {
            var end = t.plannedEnd
            if i + 1 < temps.count { end = min(end, temps[i + 1].start) }
            if let s = suspendStarts.first(where: { $0 > t.start }) { end = min(end, s) }
            let start = max(t.start, from)
            end = min(end, to)
            if end > start { steps.append(Step(start: start, end: end, rate: t.rate)) }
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
