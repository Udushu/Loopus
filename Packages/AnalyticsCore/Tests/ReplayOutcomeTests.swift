import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// `replay.outcome` v1 and cycle picking (ADR 0017). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private func sample(_ id: String, _ minutes: Double, _ mgdL: Double) -> GlucoseSample {
    GlucoseSample(id: id, measuredAt: at(minutes), glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "synthetic-cgm")
}

private func readings(every minutes: Double = 5, from: Double, to: Double, skipping gap: ClosedRange<Double>? = nil,
                      _ value: (Double) -> Double) -> [GlucoseSample] {
    stride(from: from, through: to, by: minutes).compactMap { m in
        if let gap, gap.contains(m) { return nil }
        return sample("r\(Int(m))", m, value(m))
    }
}

private func anchor(_ minutes: Double, _ kind: ReplayAnchorKind = .reportedCycle) -> ReplayAnchor {
    ReplayAnchor(sourceID: "c", anchorAt: at(minutes), uploadedAt: at(minutes).addingTimeInterval(20), kind: kind,
                 sourceDiscriminator: "loop://synthetic-a")
}

private func flatForecast(_ mgdL: Double, from minutes: Double, points: Int = 37) -> ReplayForecast {
    ReplayForecast(sourceID: "c", startAt: at(minutes), interval: 300, valuesMgdL: Array(repeating: mgdL, count: points),
                   intervalIsAssumed: true)
}

private func evaluate(_ samples: [GlucoseSample], anchor a: ReplayAnchor, forecast: ReplayForecast?, now: Double) -> [ReplayOutcome] {
    ReplayOutcomeEvaluation.outcomes(anchor: a, forecast: forecast, samples: samples.shuffled(), now: at(now))
}

@Suite("Cycle replay: outcome (ADR 0017)")
struct ReplayOutcomeTests {
    @Test func rp08ErrorIsForecastMinusMeasuredFromTheOriginalForecast() {
        let samples = readings(from: -30, to: 200) { _ in 100 }
        let outcomes = evaluate(samples, anchor: anchor(0), forecast: flatForecast(120, from: 0), now: 400)
        #expect(outcomes.map(\.horizonMinutes) == [15, 30, 60, 120])
        let thirty = outcomes[1]
        #expect(thirty.targetAt == at(30))
        #expect(thirty.forecastMgdL == 120 && thirty.actualMgdL == 100)
        #expect(thirty.signedErrorMgdL == 20) // positive: the forecast was higher
        #expect(thirty.method == .timeline)
        #expect(abs(GlucoseValue(mgdL: 20).value(in: .mmolL) - 1.11) < 0.005)
        #expect(outcomes.allSatisfy { $0.unavailable == nil })
    }

    @Test func rp09GapFutureAndShortForecastAreUnavailable() {
        // Readings stop from 20 to 50 min: the 30-min target is in a gap with no reading within 150 s.
        let samples = readings(from: -30, to: 200, skipping: 20...50) { _ in 100 }
        let outcomes = evaluate(samples, anchor: anchor(0), forecast: flatForecast(110, from: 0, points: 14), now: 90)
        #expect(outcomes[0].unavailable == nil) // 15 min
        #expect(outcomes[1].unavailable == .noReading)
        #expect(outcomes[1].forecastMgdL == 110 && outcomes[1].actualMgdL == nil && outcomes[1].signedErrorMgdL == nil)
        #expect(outcomes[2].unavailable == nil) // 14 values reach 65 min
        #expect(outcomes[3].unavailable == .beyondForecast) // never extrapolated
        let early = evaluate(samples, anchor: anchor(0), forecast: flatForecast(110, from: 0), now: 45)
        #expect(early[2].unavailable == .notYetObserved && early[3].unavailable == .notYetObserved)
        #expect(early[2].forecastMgdL == 110)
    }

    @Test func rp09NearestReadingWithinToleranceIsUsedWithItsTime() {
        // One lone reading 2 min after the 60-min target, its neighbours too far for the line.
        let samples = readings(from: -30, to: 40) { _ in 100 } + [sample("lone", 62, 140)] + readings(from: 90, to: 200) { _ in 100 }
        let outcomes = evaluate(samples, anchor: anchor(0), forecast: flatForecast(120, from: 0), now: 400)
        #expect(outcomes[2].actualMgdL == 140)
        #expect(outcomes[2].method == .nearestReading(at(62)))
        #expect(outcomes[2].signedErrorMgdL == -20)
        let tooFar = evaluate(readings(from: -30, to: 40) { _ in 100 } + [sample("lone", 63, 140)], anchor: anchor(0),
                              forecast: flatForecast(120, from: 0), now: 400)
        #expect(tooFar[2].unavailable == .noReading)
    }

    @Test func readingAfterTheReviewTimeIsNeverUsed() {
        let samples = readings(from: -30, to: 25) { _ in 100 } + [sample("later", 32, 100)]
        let outcomes = evaluate(samples, anchor: anchor(0), forecast: flatForecast(120, from: 0), now: 30.5)
        #expect(outcomes[1].unavailable == .noReading)
    }

    @Test func forecastIsReadFromItsOwnStart() {
        // RP05 with the outcome: a forecast that starts 1 min after the cycle.
        let samples = readings(from: -30, to: 200) { _ in 100 }
        let rising = ReplayForecast(sourceID: "c", startAt: at(1), interval: 300, valuesMgdL: (0..<30).map { 100 + Double($0) },
                                    intervalIsAssumed: true)
        let outcomes = evaluate(samples, anchor: anchor(0), forecast: rising, now: 400)
        #expect(outcomes[1].forecastMgdL.map { abs($0 - 105.8) < 1e-9 } == true) // (30 − 1) / 5 = 5.8 steps
    }

    @Test func uploadOnlyAndMissingForecastGiveNoError() {
        let samples = readings(from: -30, to: 200) { _ in 100 }
        let upload = evaluate(samples, anchor: anchor(0, .uploadOnly), forecast: flatForecast(120, from: 0), now: 400)
        #expect(upload.allSatisfy { $0.unavailable == .uploadOnly && $0.signedErrorMgdL == nil })
        let none = evaluate(samples, anchor: anchor(0), forecast: nil, now: 400)
        #expect(none.allSatisfy { $0.unavailable == .noForecast })
    }

    @Test func rp10LaterEntriesAreListedNotAttributed() {
        let log = TreatmentLog(
            boluses: [BolusRecord(id: "m", at: at(20), units: 1.5, kind: .manual), BolusRecord(id: "a", at: at(40), units: 0.2, kind: .automatic),
                      BolusRecord(id: "before", at: at(-5), units: 1, kind: .manual)],
            carbs: [CarbRecord(id: "c", at: at(10), grams: 30, absorptionMinutes: nil), CarbRecord(id: "late", at: at(130), grams: 10, absorptionMinutes: nil)],
            unquantifiedBoluses: [UnquantifiedBolus(id: "u", at: at(50))]
        )
        let covered = HalfOpenDateInterval(start: at(-600), end: at(600))
        let later = ReplayOutcomeEvaluation.laterEntries(after: at(0), log: log, covered: covered, now: at(400))
        #expect(later.carbs.map(\.id) == ["c"])
        #expect(later.manualBoluses.map(\.id) == ["m"])
        #expect(later.automaticBoluses.map(\.id) == ["a"])
        #expect(later.unquantifiedBoluses == 1)
        #expect(later.isCovered && !later.isEmpty)
        #expect(later.interval.end == at(120))

        let quiet = ReplayOutcomeEvaluation.laterEntries(after: at(200), log: log, covered: covered, now: at(400))
        #expect(quiet.isEmpty && quiet.isCovered) // "none logged"
        let unknown = ReplayOutcomeEvaluation.laterEntries(after: at(200), log: log, covered: nil, now: at(400))
        #expect(unknown.isEmpty && !unknown.isCovered) // not "none logged": not downloaded
        let cut = ReplayOutcomeEvaluation.laterEntries(after: at(0), log: log, covered: covered, now: at(30))
        #expect(cut.interval.end == at(30) && cut.manualBoluses.map(\.id) == ["m"])
    }

    @Test func sharedMatcherKeepsTheForecastReportRule() {
        // Equally near readings: the earlier one, as `analysis.forecast` always did.
        let samples = [sample("a", 0, 100), sample("b", 4, 120)]
        let timeline = GlucoseTimeline(samples: [], interval: HalfOpenDateInterval(start: at(-10), end: at(10))!)
        let m = ForecastMatching.actual(at: at(2), timeline: timeline, readings: samples)
        #expect(m?.mgdL == 100 && m?.method == .nearestReading(at(0)))
        #expect(ForecastEvaluation.matchTolerance == ForecastMatching.tolerance)
    }
}

@Suite("Cycle replay: picking and the synthetic day (ADR 0017)")
struct ReplayPickTests {
    private func cycles(_ minutes: [Double]) -> [ReplayCycle] {
        minutes.enumerated().map { i, m in
            let t = ReplayTelemetry(sourceID: "c\(i)", uploadedAt: at(m), device: "loop://synthetic-a", hasLoop: true, loopAt: at(m))
            return ReplayCycle(anchor: ReplayAnchor(sourceID: t.sourceID, anchorAt: at(m), uploadedAt: at(m), kind: .reportedCycle,
                                                    sourceDiscriminator: t.device), original: t)
        }
    }

    @Test func aTapPicksTheNearestCycleWithItsOffset() {
        let c = cycles([0, 5, 10, 30])
        #expect(ReplayBuilder.pick(near: at(6), in: c) == .cycle(index: 1, offset: -60))
        #expect(ReplayBuilder.pick(near: at(7.5), in: c) == .cycle(index: 1, offset: -150)) // tie: the earlier
        #expect(ReplayBuilder.pick(near: at(10), in: c) == .cycle(index: 2, offset: 0))
        #expect(ReplayBuilder.pick(near: at(-2), in: c) == .cycle(index: 0, offset: 120))
    }

    @Test func aTapInAGapIsAGapNotACycle() {
        let c = cycles([0, 5, 10, 30])
        #expect(ReplayBuilder.pick(near: at(20), in: c) == .gap(previous: 2, next: 3))
        #expect(ReplayBuilder.pick(near: at(40), in: c) == .gap(previous: 3, next: nil))
        #expect(ReplayBuilder.pick(near: at(-10), in: c) == .gap(previous: nil, next: 0))
        #expect(ReplayBuilder.pick(near: at(0), in: []) == .gap(previous: nil, next: nil))
    }

    @Test func syntheticDayHasEveryAwkwardCase() {
        let samples = readings(from: 0, to: 600, skipping: 300...340) { 110 + 30 * sin($0 / 50) }
        let odd: [String: SyntheticReplay.Oddity] = ["r100": .duplicateUpload, "r200": .failureWithoutCycleTime,
                                                     "r400": .staleRepeat, "r500": .noForecast]
        let uploads = SyntheticReplay.uploads(for: samples, oddities: odd)
        let w = ReplayBuilder.window(uploads: uploads, in: HalfOpenDateInterval(start: at(-1), end: at(700))!)
        #expect(w.reportedCycleCount == samples.count)
        #expect(w.cycles.first { $0.id == "syn-cycle-r100" }?.alternates.map(\.sourceID) == ["syn-cycle-r100-copy"])
        #expect(w.cycles.contains { $0.id == "syn-cycle-r200-failed" && $0.anchor.kind == .uploadOnly })
        #expect(w.cycles.first { $0.id == "syn-cycle-r400-stale" }?.flags == [.repeatsEarlierCycleTime])
        #expect(w.cycles.first { $0.id == "syn-cycle-r500" }?.original.forecast == .notStored)
        #expect(w.cycles.contains { ($0.original.iob ?? 0) < 0 }) // negative IOB is in the pattern
        #expect(!w.cycles.contains { $0.anchor.anchorAt > at(300) && $0.anchor.anchorAt < at(340) }) // the gap has no cycles
        let f = SyntheticReplay.forecast(id: "syn-cycle-r100", samples: samples, oddities: odd)
        #expect(f?.startAt == at(100) && f?.interval == 300)
        #expect(SyntheticReplay.forecast(id: "syn-cycle-r500", samples: samples, oddities: odd) == nil)
        // Same readings, same uploads.
        #expect(SyntheticReplay.uploads(for: samples, oddities: odd) == uploads)
    }

    @Test func failureReasonsAreShownAsReportedButSafely() {
        #expect(ReplayBuilder.displayableFailure("Synthetic failure") == "Synthetic failure")
        #expect(ReplayBuilder.displayableFailure("Line one\nline\ttwo") == "Line one line two")
        #expect(ReplayBuilder.displayableFailure(String(repeating: "x", count: 300))?.count == ReplayBuilder.failureReasonLength)
        #expect(ReplayBuilder.displayableFailure("Request to https://example.test failed") == nil)
        #expect(ReplayBuilder.displayableFailure("bad TOKEN") == nil)
        #expect(ReplayBuilder.displayableFailure("   ") == nil)
        #expect(ReplayBuilder.displayableFailure(nil) == nil)
    }

    /// RP16: 90 days of 5-minute cycles. One day is built from its own uploads only, and quickly.
    @Test func rp16NinetyDenseDaysBuildOneDayAtATime() {
        let days = 90.0
        let samples = readings(from: 0, to: days * 1440 - 5) { 120 + 40 * sin($0 / 90) }
        var odd: [String: SyntheticReplay.Oddity] = [:]
        for (i, s) in samples.enumerated() where i % 37 == 0 { odd[s.id] = .duplicateUpload }
        let uploads = SyntheticReplay.uploads(for: samples, oddities: odd)
        #expect(uploads.count > 26_000)

        let day = HalfOpenDateInterval(start: at(45 * 1440), end: at(46 * 1440))!
        let read = ReplayBuilder.uploadInterval(for: day)
        // What the cache read returns for the day.
        let fetched = uploads.filter { read.contains($0.uploadedAt) }
        let clock = ContinuousClock()
        var window: ReplayWindow?
        let elapsed = clock.measure { window = ReplayBuilder.window(uploads: fetched, in: day) }
        #expect(window?.reportedCycleCount == 288)
        #expect(window?.cycles.allSatisfy { day.contains($0.anchor.anchorAt) } == true)
        // Generous on a shared CI machine; the target on a phone is 1 s for the whole day load.
        #expect(elapsed < .seconds(1), "Building one day took \(elapsed)")
    }
}
