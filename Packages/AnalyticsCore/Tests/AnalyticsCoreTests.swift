import Foundation
import Testing
@testable import AnalyticsCore
import Domain

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func sample(_ minute: Int, _ mgdL: Double) -> GlucoseSample {
    GlucoseSample(id: "s\(minute)", measuredAt: t0.addingTimeInterval(Double(minute) * 60),
                  glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "test")
}

@Suite("Synthetic generator")
struct SyntheticTests {
    @Test func deterministicForSameSeed() {
        let a = SyntheticCGMGenerator(seed: 7).generate(endingAt: t0, hours: 24)
        let b = SyntheticCGMGenerator(seed: 7).generate(endingAt: t0, hours: 24)
        #expect(a == b)
        #expect(a.count == 288)
    }

    @Test func differentSeedsDiffer() {
        let a = SyntheticCGMGenerator(seed: 1).generate(endingAt: t0, hours: 3)
        let b = SyntheticCGMGenerator(seed: 2).generate(endingAt: t0, hours: 3)
        #expect(a.map(\.glucose) != b.map(\.glucose))
    }

    @Test func valuesArePlausibleAndOrdered() {
        let s = SyntheticCGMGenerator().generate(endingAt: t0, hours: 24)
        #expect(s.allSatisfy { (40...400).contains($0.glucose.mgdL) })
        #expect(zip(s, s.dropFirst()).allSatisfy { $0.measuredAt < $1.measuredAt })
        #expect(s.last!.measuredAt <= t0)
        #expect(Set(s.map(\.id)).count == s.count)
    }

    @Test func gapsAreOmitted() {
        let s = SyntheticCGMGenerator().generate(endingAt: t0, hours: 1, gaps: [3..<9])
        #expect(s.count == 6)
    }

    @Test func forecastStartsAtLastObservation() {
        let s = SyntheticCGMGenerator().generate(endingAt: t0, hours: 2)
        let f = SyntheticForecast.generate(after: s, minutes: 60)
        #expect(f.first?.date == s.last?.measuredAt)
        #expect(f.count == 13)
        #expect(SyntheticForecast.generate(after: []).isEmpty)
    }
}

@Suite("Timeline gap policy")
struct TimelineTests {
    @Test func tenMinuteGapIsBridgedLongerIsNot() {
        let samples = [sample(0, 100), sample(5, 100), sample(15, 100), sample(45, 100), sample(50, 100)]
        let segs = Timeline.continuousSegments(samples)
        #expect(segs.map { $0.samples.count } == [3, 2])
    }

    @Test func unsortedInputIsSorted() {
        let segs = Timeline.continuousSegments([sample(10, 1), sample(0, 1), sample(5, 1)])
        #expect(segs.count == 1)
        #expect(segs[0].samples.map(\.id) == ["s0", "s5", "s10"])
    }

    @Test func emptyInput() {
        #expect(Timeline.continuousSegments([]).isEmpty)
    }
}

@Suite("Demo band summary and coverage")
struct SummaryTests {
    @Test func noSamplesMeansUnavailableNotZero() {
        let s = SampleBandSummary(samples: [])
        #expect(s.fraction(.inRange) == nil)
        #expect(SampleCoverage(observed: 0, window: 0).percent == nil)
    }

    @Test func fractionsSumToOne() {
        let samples = [sample(0, 50), sample(5, 60), sample(10, 100), sample(15, 200), sample(20, 300)]
        let s = SampleBandSummary(samples: samples)
        let sum = GlucoseBand.allCases.compactMap { s.fraction($0) }.reduce(0, +)
        #expect(abs(sum - 1) < 1e-12)
        #expect(s.fraction(.inRange) == 0.2)
    }

    @Test func coverage() {
        let c = SampleCoverage(observed: 144, window: 24 * 3600)
        #expect(c.expected == 288)
        #expect(c.percent == 50)
        #expect(c.isLowConfidence)
        #expect(SampleCoverage(observed: 288, window: 24 * 3600).isLowConfidence == false)
        #expect(c.missing == 144)
        #expect(SampleCoverage(observed: 300, window: 24 * 3600).missing == 0)
    }
}
