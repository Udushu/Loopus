import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// `replay.search` v1 (ADR 0017, PR 5). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private func sample(_ minutes: Double, _ mgdL: Double = 100) -> GlucoseSample {
    GlucoseSample(id: "r\(Int(minutes))", measuredAt: at(minutes), glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "synthetic-cgm")
}

private func upload(_ id: String, _ minutes: Double?, uploadedAt: Double? = nil, forecast: Bool = false,
                    failure: String? = nil, suspended: Bool? = nil) -> ReplayTelemetry {
    let up = uploadedAt ?? (minutes ?? 0) + 0.3
    return ReplayTelemetry(sourceID: id, uploadedAt: at(up), device: "loop://synthetic-a", hasLoop: true, loopAt: minutes.map(at),
                           failureReason: failure, hasPump: true, suspended: suspended,
                           forecast: forecast ? .stored(spacingChecked: true) : .notStored)
}

private func flat(_ id: String, from minutes: Double, _ mgdL: Double) -> LoopForecast {
    LoopForecast(id: id, issuedAt: at(minutes), startAt: at(minutes), interval: 300, valuesMgdL: Array(repeating: mgdL, count: 30))
}

/// Readings every 5 minutes at 100 mg/dL from −20 to 200 minutes, none from 40 to 60.
private let readings = stride(from: -20.0, through: 200, by: 5).filter { !(40...60).contains($0) }.map { sample($0) }

private let uploads: [ReplayTelemetry] = [
    upload("c0", 0, forecast: true),                        // error 0
    upload("c1", 5, forecast: true),                        // error +60 at 60 min
    upload("c2", 10, failure: "Synthetic failure", suspended: true),
    upload("c3", 15), upload("c3-copy", 15, uploadedAt: 16), // repeated
    upload("u4", nil, uploadedAt: 22),                       // no cycle time
    upload("c5", 25, failure: "   ", suspended: false),      // blank failure text is not a failure
    upload("c6", 30, forecast: true),                        // error −40 at 60 min, at the threshold
    upload("c7", 50),                                        // reading 15 min before
    upload("c8", 190, forecast: true),                       // target after now
]

private let forecasts: [String: LoopForecast] = [
    "c0": flat("c0", from: 0, 100), "c1": flat("c1", from: 5, 160), "c6": flat("c6", from: 30, 60), "c8": flat("c8", from: 190, 300),
]

private let window = ReplayBuilder.window(uploads: uploads, in: HalfOpenDateInterval(start: at(-10), end: at(300))!)

private func search(_ criteria: Set<ReplaySearchCriterion>, horizon: Int = 60, threshold: Double = 40) throws -> [ReplaySearchMatch] {
    try ReplaySearch.matches(in: window, query: ReplaySearchQuery(criteria: criteria, horizonMinutes: horizon, thresholdMgdL: threshold),
                             samples: readings, forecasts: forecasts, now: at(230))
}

@Suite("Cycle replay: search (ADR 0017)")
struct ReplaySearchTests {
    /// RP21: each criterion gives exactly the expected anchors.
    @Test func rp21EachCriterionHasItsExactAnchors() throws {
        #expect(try search([.failureReported]).map(\.cycleID) == ["c2"])
        #expect(try search([.uploadOnly]).map(\.cycleID) == ["u4"])
        #expect(try search([.pumpSuspended]).map(\.cycleID) == ["c2"])
        #expect(try search([.repeatedUploads]).map(\.cycleID) == ["c3"])
        #expect(try search([.cgmGapAtAnchor]).map(\.cycleID) == ["c7"])
        let errors = try search([.forecastError])
        #expect(errors.map(\.cycleID) == ["c1", "c6"]) // c8's target is not over yet: never a match
        #expect(errors.map(\.signedErrorMgdL) == [60, -40])
        #expect(try search([.forecastError], threshold: 41).map(\.cycleID) == ["c1"])
        // At 15 minutes c6's target falls in the gap: no measured value, so no match.
        #expect(try search([.forecastError], horizon: 15).map(\.cycleID) == ["c1"])
        #expect(try search([]).isEmpty)
    }

    /// RP21: any of the chosen criteria, oldest first, each match listing what it met in a fixed order.
    @Test func rp21AnyCriterionStableOrder() throws {
        let all = Set(ReplaySearchCriterion.allCases)
        let matches = try search(all)
        #expect(matches.map(\.cycleID) == ["c1", "c2", "c3", "u4", "c6", "c7"])
        #expect(matches.first { $0.cycleID == "c2" }?.criteria == [.failureReported, .pumpSuspended])
        #expect(matches.map(\.anchorAt) == matches.map(\.anchorAt).sorted())
        #expect(try search(all) == matches) // the same input gives the same list
    }

    /// RP21: a cancelled search stops and returns nothing.
    @Test func rp21CancelledSearchStops() async {
        let task = Task { () throws -> [ReplaySearchMatch] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try search(Set(ReplaySearchCriterion.allCases))
        }
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }

    @Test func rangeAndChunksAreBoundedByTheCache() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let today = at(12 * 60)
        let range = ReplaySearch.range(days: 14, endingOn: today, oldest: nil, calendar: calendar)
        #expect(range.start == at(-13 * 1440) && range.end == at(1440))
        let short = ReplaySearch.range(days: 14, endingOn: today, oldest: at(-2 * 1440 + 300), calendar: calendar)
        #expect(short.start == at(-2 * 1440))
        let pieces = ReplaySearch.chunks(range, days: 3, calendar: calendar)
        #expect(pieces.count == 5 && pieces.first?.start == range.start && pieces.last?.end == range.end)
        #expect(zip(pieces, pieces.dropFirst()).allSatisfy { $0.end == $1.start })
    }

    /// RP21: 90 days of 5-minute cycles, searched with every criterion, a few days at a time as the app does.
    @Test func rp21NinetyDaysWithinTarget() throws {
        let days = 90
        let samples = (0..<(days * 288)).map { i in sample(Double(i) * 5, 120 + 40 * sin(Double(i) / 18)) }
        var all: [ReplayTelemetry] = []
        var stored: [String: LoopForecast] = [:]
        for (i, s) in samples.enumerated() {
            let minutes = Double(i) * 5 + 0.5
            all.append(upload("c\(i)", minutes, forecast: true, failure: i % 97 == 0 ? "Synthetic failure" : nil, suspended: i % 211 == 0))
            if i % 37 == 0 { all.append(upload("c\(i)-copy", minutes, uploadedAt: minutes + 1, forecast: true)) }
            stored["c\(i)"] = flat("c\(i)", from: minutes, s.glucose.mgdL)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let range = HalfOpenDateInterval(start: at(0), end: at(Double(days) * 1440))!
        let query = ReplaySearchQuery(criteria: Set(ReplaySearchCriterion.allCases))
        let clock = ContinuousClock()
        var found = 0
        var cycles = 0
        let elapsed = try clock.measure {
            for chunk in ReplaySearch.chunks(range, calendar: calendar) {
                let read = ReplayBuilder.uploadInterval(for: chunk)
                let w = ReplayBuilder.window(uploads: all.filter { read.contains($0.uploadedAt) }, in: chunk)
                cycles += w.cycles.count
                let near = samples.filter { $0.measuredAt >= chunk.start.addingTimeInterval(-600) && $0.measuredAt < chunk.end.addingTimeInterval(9000) }
                found += try ReplaySearch.matches(in: w, query: query, samples: near, forecasts: stored, now: range.end).count
            }
        }
        #expect(cycles == days * 288)
        #expect(found > 0)
        // Generous on a shared CI machine running a debug build; measured, and the time is in the message.
        #expect(elapsed < .seconds(30), "Searching 90 days took \(elapsed)")
    }
}
