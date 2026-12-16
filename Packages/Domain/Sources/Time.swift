import Foundation

/// Injectable source of the current instant. Named `WallClock` to avoid clashing with Swift's `Clock`.
public protocol WallClock: Sendable {
    var now: Date { get }
}

public struct SystemWallClock: WallClock {
    public init() {}
    public var now: Date { Date() }
}

public struct FixedWallClock: WallClock {
    public let now: Date
    public init(_ now: Date) { self.now = now }
}

/// Half-open interval [start, end). An event exactly at `end` belongs to the next interval (spec T02).
/// Foundation's `DateInterval.contains` is closed at both ends, so it is not used for reporting.
public struct HalfOpenDateInterval: Sendable, Hashable, Codable {
    public let start: Date
    public let end: Date

    /// Returns nil when `end` is before `start`.
    public init?(start: Date, end: Date) {
        guard end >= start else { return nil }
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    public func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }

    /// Overlap of two half-open intervals, or nil if they do not overlap.
    public func intersection(_ other: HalfOpenDateInterval) -> HalfOpenDateInterval? {
        let s = max(start, other.start)
        let e = min(end, other.end)
        guard e > s else { return nil }
        return HalfOpenDateInterval(start: s, end: e)
    }
}

/// Display-only freshness of the newest reading. These are not clinical alarms (spec §2).
public enum Freshness: String, Sendable, Equatable {
    case current
    case warning
    case stale
    case noData

    public var title: String {
        switch self {
        case .current: "Current"
        case .warning: "Getting old"
        case .stale: "Stale"
        case .noData: "No data"
        }
    }
}

public struct FreshnessPolicy: Sendable, Equatable {
    public var warningAfter: TimeInterval
    public var staleAfter: TimeInterval

    /// Proposed defaults: warning after 10 minutes, stale after 15 minutes from the source timestamp.
    public static let `default` = FreshnessPolicy(warningAfter: 10 * 60, staleAfter: 15 * 60)

    public init(warningAfter: TimeInterval, staleAfter: TimeInterval) {
        self.warningAfter = warningAfter
        self.staleAfter = staleAfter
    }

    public func classify(sourceTimestamp: Date?, now: Date) -> Freshness {
        guard let sourceTimestamp else { return .noData }
        let age = now.timeIntervalSince(sourceTimestamp)
        if age >= staleAfter { return .stale }
        if age >= warningAfter { return .warning }
        return .current
    }
}

public extension FreshnessPolicy {
    /// Allowed thresholds in whole minutes (owner decision: editable, display only).
    static let minuteRange: ClosedRange<Int> = 5...60

    /// A policy from whole minutes, or nil unless both are in `minuteRange` and stale is later than warning.
    init?(warningMinutes: Int, staleMinutes: Int) {
        guard Self.minuteRange.contains(warningMinutes),
              Self.minuteRange.contains(staleMinutes),
              staleMinutes > warningMinutes else { return nil }
        self.init(warningAfter: Double(warningMinutes) * 60, staleAfter: Double(staleMinutes) * 60)
    }

    var warningMinutes: Int { Int((warningAfter / 60).rounded()) }
    var staleMinutes: Int { Int((staleAfter / 60).rounded()) }
}

/// How often the app refreshes while it is in the foreground. Background refreshes do not use it: iOS picks their time (ADR 0013).
public enum PollingInterval: Int, CaseIterable, Sendable, Codable {
    case seconds30 = 30
    case seconds60 = 60
    case minutes2 = 120
    case minutes5 = 300

    public static let `default` = PollingInterval.seconds60

    public var seconds: TimeInterval { TimeInterval(rawValue) }

    public var title: String {
        switch self {
        case .seconds30: "30 s"
        case .seconds60: "60 s"
        case .minutes2: "2 min"
        case .minutes5: "5 min"
        }
    }
}
