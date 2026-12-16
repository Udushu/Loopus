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

@Suite("Glucose extremes")
struct GlucoseExtremesTests {
    @Test func noReadingsGiveNoExtremes() {
        #expect(GlucoseExtremes([]) == nil)
    }

    @Test func findsLowestAndHighest() {
        let e = GlucoseExtremes([sample(0, 120), sample(5, 64), sample(10, 210), sample(15, 150)])
        #expect(e?.lowest.id == "s5")
        #expect(e?.highest.id == "s10")
    }

    @Test func newestWinsATieInAnyOrder() {
        let samples = [sample(0, 64), sample(5, 210), sample(10, 64), sample(15, 210)]
        for input in [samples, samples.reversed()] {
            let e = GlucoseExtremes(input)
            #expect(e?.lowest.id == "s10")
            #expect(e?.highest.id == "s15")
        }
    }

    @Test func oneReadingIsBoth() {
        let e = GlucoseExtremes([sample(0, 100)])
        #expect(e?.lowest == e?.highest)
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
