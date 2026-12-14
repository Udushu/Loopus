import Foundation

/// When to refresh next while the app is in the foreground. Pure and deterministic given `random`,
/// so the schedule is unit-tested without a clock. Never used in the background: Loopus is not an alarm.
///
/// - After a success the next refresh is one polling interval away.
/// - After failures the delay grows exponentially with full jitter between the interval and
///   `min(cap, interval × 2^failures)`, so many phones do not retry in step.
/// - A server `Retry-After` is honoured (up to `maxRetryAfter`), never undercut.
public struct RefreshBackoff: Sendable, Equatable {
    public var interval: TimeInterval
    public var cap: TimeInterval
    public var maxRetryAfter: TimeInterval

    public init(interval: TimeInterval, cap: TimeInterval = 15 * 60, maxRetryAfter: TimeInterval = 60 * 60) {
        self.interval = max(1, interval)
        self.cap = max(self.interval, cap)
        self.maxRetryAfter = maxRetryAfter
    }

    /// The upper bound of the jitter window after `consecutiveFailures` failures.
    public func ceiling(consecutiveFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return interval }
        // 2^failures without overflow: past 2^20 the cap has long been reached.
        let factor = pow(2, Double(min(failures, 20)))
        return min(cap, interval * factor)
    }

    /// Seconds until the next attempt. `random` must be in `0..<1`; pass `.random(in: 0..<1)` in the app.
    public func delay(consecutiveFailures failures: Int, retryAfter: TimeInterval? = nil, random: Double) -> TimeInterval {
        let r = min(max(random, 0), 1)
        let upper = ceiling(consecutiveFailures: failures)
        let jittered = interval + r * (upper - interval)
        guard let retryAfter, retryAfter > 0 else { return jittered }
        return max(jittered, min(retryAfter, maxRetryAfter))
    }
}
