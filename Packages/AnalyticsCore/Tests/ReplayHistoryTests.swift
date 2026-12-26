import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Earlier forecasts and reported IOB/COB lanes (ADR 0017, PR 4). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private func upload(_ id: String, _ minutes: Double, loop: Bool = true, forecast: Bool = true,
                    iob: Double? = nil, iobAt: Double? = nil, cob: Double? = nil, cobAt: Double? = nil) -> ReplayTelemetry {
    ReplayTelemetry(sourceID: id, uploadedAt: at(minutes + 0.3), device: "loop://synthetic-a", hasLoop: true,
                    loopAt: loop ? at(minutes) : nil, iob: iob, iobAt: iobAt.map(at), cob: cob, cobAt: cobAt.map(at),
                    forecast: forecast ? .stored(spacingChecked: true) : .notStored)
}

@Suite("Cycle replay: earlier forecasts (ADR 0017)")
struct ReplayForecastHistoryTests {
    /// RP19: three earlier forecasts, each from its own start; upload-only and rejected ones left out and counted.
    @Test func rp19EachForecastFromItsOwnStartOthersCounted() throws {
        let uploads = [
            upload("c1", 0), upload("c2", 5), upload("c3", 10, forecast: false), upload("u4", 12, loop: false),
            upload("c5", 15), upload("c6", 20), upload("c7", 25),
        ]
        let cycles = ReplayBuilder.window(uploads: uploads, in: try #require(HalfOpenDateInterval(start: at(-10), end: at(60)))).cycles
        let chosen = try #require(cycles.firstIndex { $0.id == "c7" })
        let previous = ReplayForecastHistory.previous(before: chosen, in: cycles, count: 5)
        #expect(previous.cycles.map(\.id) == ["c6", "c5", "c3", "c2", "c1"]) // newest first, reported cycles only
        #expect(previous.skippedUploadOnly == 1)

        // Each stored forecast starts a little before its own cycle; c5's has a value that is not a number.
        let stored: [String: LoopForecast] = [
            "c6": LoopForecast(id: "c6", issuedAt: at(20), startAt: at(19.5), interval: 300, valuesMgdL: [110, 112, 114]),
            "c5": LoopForecast(id: "c5", issuedAt: at(15), startAt: at(14.5), interval: 300, valuesMgdL: [110, .nan, 114]),
            "c2": LoopForecast(id: "c2", issuedAt: at(5), startAt: at(4), interval: 300, valuesMgdL: [100, 101]),
            "c1": LoopForecast(id: "c1", issuedAt: at(0), startAt: at(-1), interval: 300, valuesMgdL: [95]),
        ]
        var read: [String] = []
        let history = ReplayForecastHistory.build(anchorID: "c7", requested: 5, previous: previous.cycles,
                                                  skippedUploadOnly: previous.skippedUploadOnly) { t in
            read.append(t.sourceID)
            return stored[t.sourceID]
        }
        #expect(history.forecasts.map(\.id) == ["c6", "c2", "c1"])
        #expect(history.forecasts.map(\.forecast.startAt) == [at(19.5), at(4), at(-1)]) // own start, not the cycle time
        #expect(history.forecasts.map(\.cycleAt) == [at(20), at(5), at(0)])
        #expect(history.forecasts[0].forecast.value(at: at(24.5)) == 112)
        #expect(history.rejected == 1 && history.notStored == 1 && history.skippedUploadOnly == 1 && history.cyclesFound == 5)
        #expect(!read.contains("c3")) // nothing is read for an upload without a stored forecast
    }

    @Test func countIsBoundedAndTheStartOfADayHasFewer() throws {
        let uploads = (0..<10).map { upload("c\($0)", Double($0) * 5) }
        let cycles = ReplayBuilder.window(uploads: uploads, in: try #require(HalfOpenDateInterval(start: at(-10), end: at(60)))).cycles
        #expect(ReplayForecastHistory.previous(before: 9, in: cycles, count: 20).cycles.count == ReplayForecastHistory.maxCount)
        #expect(ReplayForecastHistory.previous(before: 2, in: cycles, count: 3).cycles.map(\.id) == ["c1", "c0"])
        #expect(ReplayForecastHistory.previous(before: 0, in: cycles, count: 3).cycles.isEmpty)
    }
}

@Suite("Cycle replay: reported IOB and COB lanes (ADR 0017)")
struct ReplayReportedLanesTests {
    /// RP20: negative IOB kept, missing COB not zero, a gap not bridged.
    @Test func rp20NoZeroFillNoBridgingNegativeKept() {
        let uploads = [
            upload("a", 0, iob: 0.4, iobAt: 0, cob: 12, cobAt: 0),
            upload("b", 5, iob: -0.35, iobAt: 5), // COB not reported
            upload("c", 10, iob: -0.1, iobAt: 9.5, cob: 8, cobAt: 9.5),
            // 25 minutes without uploads
            upload("d", 35, iob: 0.2, cob: 0, cobAt: 35), // IOB without its own time
        ]
        let iob = ReplayReportedLanes.iob(uploads)
        #expect(iob.runs.count == 2)
        #expect(iob.runs[0].map(\.value) == [0.4, -0.35, -0.1])
        #expect(iob.runs[0][2].at == at(9.5)) // at its own time, not the cycle time
        #expect(iob.runs[1].first?.atIsUploadTime == true && iob.runs[1].first?.at == at(35.3))

        let cob = ReplayReportedLanes.cob(uploads)
        #expect(cob.runs.flatMap { $0 }.map(\.value) == [12, 8, 0]) // nothing for "b", and a reported zero stays
        #expect(cob.runs.count == 2) // 0 → 9.5 within 10 min; 9.5 → 35 is a gap
        #expect(!cob.runs.flatMap { $0 }.contains { $0.at == at(5) })
    }

    @Test func repeatedUploadsAreDrawnOnceAndRunsAreCut() {
        let uploads = [
            upload("a", 0, iob: 1, iobAt: 0),
            ReplayTelemetry(sourceID: "a-copy", uploadedAt: at(1), device: "loop://synthetic-a", hasLoop: true, loopAt: at(0),
                            iob: 1.5, iobAt: at(0)), // a later upload of the same cycle
            upload("b", 5, iob: 0.9, iobAt: 5),
            upload("c", 10, iob: 0.8, iobAt: 10),
        ]
        let iob = ReplayReportedLanes.iob(uploads)
        #expect(iob.runs == [[ReplayReportedPoint(at: at(0), value: 1, atIsUploadTime: false),
                              ReplayReportedPoint(at: at(5), value: 0.9, atIsUploadTime: false),
                              ReplayReportedPoint(at: at(10), value: 0.8, atIsUploadTime: false)]])
        #expect(iob.within(at(4), at(20)).first?.map(\.value) == [0.9, 0.8])
        #expect(iob.within(at(20), at(30)).isEmpty)
        #expect(ReplayReportedLanes.iob([]).isEmpty)
    }
}
