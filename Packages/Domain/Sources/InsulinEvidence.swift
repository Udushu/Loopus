import Foundation

/// A moment when Loop was seen uploading (a Loop device status). Evidence that the phone and Loop were
/// working, so the time between temp basals can be estimated from the schedule (ADR 0008).
public struct LoopActivity: Sendable, Hashable {
    public let at: Date
    /// The pump reported that it was suspended.
    public let isSuspended: Bool

    public init(at: Date, isSuspended: Bool = false) {
        self.at = at
        self.isSuspended = isSuspended
    }
}

/// Profiles by the time they took effect. Each applies until the next one starts; before the first
/// one the schedule is unknown. Old records are never read with today's settings (spec §5).
public struct ProfileHistory: Sendable, Hashable {
    /// Oldest first, each with a start time.
    public let versions: [TherapyProfile]

    public init(_ profiles: [TherapyProfile]) {
        versions = profiles.filter { $0.startAt != nil }
            .enumerated()
            .sorted { ($0.element.startAt!, $0.offset) < ($1.element.startAt!, $1.offset) }
            .map(\.element)
    }

    public static let empty = ProfileHistory([])

    /// The version in effect at `date`, or nil before the first.
    public func version(at date: Date) -> TherapyProfile? {
        versions.last { $0.startAt! <= date }
    }

    /// The parts of `interval` with a known profile, oldest first.
    public func spans(in interval: HalfOpenDateInterval) -> [(interval: HalfOpenDateInterval, profile: TherapyProfile)] {
        var result: [(interval: HalfOpenDateInterval, profile: TherapyProfile)] = []
        for (i, profile) in versions.enumerated() {
            let end = i + 1 < versions.count ? versions[i + 1].startAt! : Date.distantFuture
            if let part = HalfOpenDateInterval(start: profile.startAt!, end: end)?.intersection(interval) {
                result.append((interval: part, profile: profile))
            }
        }
        return result
    }
}

/// A body weight entered by the user, in effect from `effectiveFrom` until the next entry.
/// Used only for the descriptive units per kg per day. Never sent anywhere.
public struct WeightEntry: Sendable, Hashable, Codable, Identifiable {
    /// Plausible weights in kg. Others are not accepted.
    public static let allowedKilograms: ClosedRange<Double> = 2...400

    public let id: UUID
    public let effectiveFrom: Date
    public let kilograms: Double

    /// Nil when the weight is not plausible.
    public init?(id: UUID = UUID(), effectiveFrom: Date, kilograms: Double) {
        guard kilograms.isFinite, Self.allowedKilograms.contains(kilograms) else { return nil }
        self.id = id
        self.effectiveFrom = effectiveFrom
        self.kilograms = kilograms
    }

    /// The weight in effect on `day`: the latest entry that starts before the day ends.
    /// Nil before the first entry; a later weight is never applied to earlier days.
    public static func kilograms(on day: HalfOpenDateInterval, in entries: [WeightEntry]) -> Double? {
        entries.filter { $0.effectiveFrom < day.end }.max { $0.effectiveFrom < $1.effectiveFrom }?.kilograms
    }
}
