import Foundation
import Testing
@testable import NightscoutClient

@Suite("Foreground refresh backoff")
struct RefreshBackoffTests {
    let b = RefreshBackoff(interval: 60)

    @Test func successWaitsOneInterval() {
        for r in [0, 0.5, 0.999] {
            #expect(b.delay(consecutiveFailures: 0, random: r) == 60)
        }
    }

    @Test func failuresGrowExponentiallyWithinJitterWindow() {
        #expect(b.ceiling(consecutiveFailures: 1) == 120)
        #expect(b.ceiling(consecutiveFailures: 2) == 240)
        #expect(b.ceiling(consecutiveFailures: 3) == 480)
        #expect(b.delay(consecutiveFailures: 3, random: 0) == 60)
        #expect(b.delay(consecutiveFailures: 3, random: 0.5) == 270)
        #expect(b.delay(consecutiveFailures: 3, random: 1) == 480)
    }

    @Test func neverExceedsCap() {
        #expect(b.ceiling(consecutiveFailures: 10) == 900)
        #expect(b.ceiling(consecutiveFailures: 10_000) == 900)
        #expect(b.delay(consecutiveFailures: 10_000, random: 0.999) <= 900)
    }

    @Test func neverFasterThanTheInterval() {
        for f in 0...12 {
            for r in [0, 0.25, 0.75, 0.999] {
                #expect(b.delay(consecutiveFailures: f, random: r) >= 60)
            }
        }
    }

    @Test func honoursRetryAfterUpToAnHour() {
        #expect(b.delay(consecutiveFailures: 1, retryAfter: 600, random: 0) == 600)
        #expect(b.delay(consecutiveFailures: 1, retryAfter: 5, random: 0) == 60)
        #expect(b.delay(consecutiveFailures: 1, retryAfter: 86_400, random: 0) == 3600)
        #expect(b.delay(consecutiveFailures: 1, retryAfter: -3, random: 0) == 60)
    }

    @Test func outOfRangeInputsAreClamped() {
        let tiny = RefreshBackoff(interval: 0, cap: 0)
        #expect(tiny.interval == 1 && tiny.cap == 1)
        #expect(b.delay(consecutiveFailures: 2, random: -1) == 60)
        #expect(b.delay(consecutiveFailures: 2, random: 7) == 240)
    }

    @Test func everyPollingChoiceStartsAtItsInterval() {
        for seconds in [30.0, 60, 120, 300] {
            let p = RefreshBackoff(interval: seconds)
            #expect(p.delay(consecutiveFailures: 0, random: 0.3) == seconds)
            #expect(p.ceiling(consecutiveFailures: 30) == 900)
        }
    }
}
