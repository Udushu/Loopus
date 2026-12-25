import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Rules of ADR 0017 (`replay.grouping` v1). Synthetic data only. RP numbers are the cycle replay test matrix.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private let hour = HalfOpenDateInterval(start: t0, end: at(60))!

private func upload(_ id: String, uploaded: Double, loop: Double?, device: String? = "loop://synthetic-a",
                    hasLoop: Bool = true, failure: String? = nil, iob: Double? = nil, iobAt: Date? = nil,
                    cob: Double? = nil, suspended: Bool? = nil) -> ReplayTelemetry {
    ReplayTelemetry(sourceID: id, uploadedAt: at(uploaded), device: device, hasLoop: hasLoop,
                    loopAt: loop.map(at), iob: iob, iobAt: iobAt, cob: cob, failureReason: failure,
                    hasPump: suspended != nil, suspended: suspended)
}

private func sample(_ id: String, _ minutes: Double, _ mgdL: Double) -> GlucoseSample {
    GlucoseSample(id: id, measuredAt: at(minutes), glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "synthetic-cgm")
}

@Suite("Cycle replay: anchors and grouping (ADR 0017)")
struct ReplayBuilderTests {
    @Test func rp01SameCycleUploadedThreeTimesIsOneCycleWithTheEarliestAsOriginal() {
        let w = ReplayBuilder.window(uploads: [
            upload("c", uploaded: 6.5, loop: 5), upload("a", uploaded: 5.3, loop: 5), upload("b", uploaded: 5.8, loop: 5),
        ], in: hour)
        #expect(w.cycles.count == 1)
        let cycle = w.cycles[0]
        #expect(cycle.anchor.kind == .reportedCycle)
        #expect(cycle.anchor.anchorAt == at(5))
        #expect(cycle.anchor.uploadedAt == at(5.3))
        #expect(cycle.original.sourceID == "a")
        #expect(cycle.alternates.map(\.sourceID) == ["b", "c"])
        #expect(cycle.uploadCount == 3)
        #expect(cycle.flags.isEmpty)
        #expect(w.reportedCycleCount == 1)
    }

    @Test func rp01EqualUploadTimesBreakTiesByRecordID() {
        let w = ReplayBuilder.window(uploads: [upload("z", uploaded: 5.5, loop: 5), upload("m", uploaded: 5.5, loop: 5)], in: hour)
        #expect(w.cycles.map(\.original.sourceID) == ["m"])
        #expect(w.cycles[0].alternates.map(\.sourceID) == ["z"])
    }

    @Test func rp01OriginalIsNotSwappedForAFullerLaterUpload() {
        let w = ReplayBuilder.window(uploads: [
            upload("sparse", uploaded: 5.2, loop: 5), upload("full", uploaded: 5.6, loop: 5, iob: 1, cob: 10),
        ], in: hour)
        #expect(w.cycles[0].original.sourceID == "sparse")
        #expect(w.cycles[0].original.iob == nil) // nothing merged in from the later upload
        #expect(w.cycles[0].alternates[0].iob == 1)
    }

    @Test func rp02DifferentDevicesAtOneTimeStaySeparate() {
        let w = ReplayBuilder.window(uploads: [
            upload("a", uploaded: 5.2, loop: 5, device: "loop://synthetic-a"),
            upload("b", uploaded: 5.4, loop: 5, device: "loop://synthetic-b"),
        ], in: hour)
        #expect(w.cycles.map(\.anchor.sourceID) == ["a", "b"])
        #expect(w.cycles.allSatisfy { $0.flags == [.timestampSharedWithOtherSource] })
        #expect(w.cycles.map(\.anchor.sourceDiscriminator) == ["loop://synthetic-a", "loop://synthetic-b"])
    }

    @Test func rp02UploadsWithoutADeviceAreNeverMerged() {
        let w = ReplayBuilder.window(uploads: [
            upload("x", uploaded: 10.3, loop: 10, device: nil), upload("y", uploaded: 10.7, loop: 10, device: ""),
        ], in: hour)
        #expect(w.cycles.count == 2)
        #expect(w.cycles.allSatisfy { $0.flags == [.sourceNotReported, .timestampSharedWithOtherSource] })
        #expect(w.cycles.allSatisfy { $0.alternates.isEmpty && $0.anchor.sourceDiscriminator == nil })
    }

    @Test func rp03UploadWithoutCycleTimeIsUploadOnlyAndStaysVisible() {
        let w = ReplayBuilder.window(uploads: [upload("f", uploaded: 15.2, loop: nil, failure: "Synthetic failure")], in: hour)
        #expect(w.cycles.count == 1)
        #expect(w.cycles[0].anchor.kind == .uploadOnly)
        #expect(w.cycles[0].anchor.anchorAt == at(15.2))
        #expect(w.cycles[0].original.failureReason == "Synthetic failure")
        #expect(w.cycles[0].original.forecast == .notStored)
        #expect(w.reportedCycleCount == 0) // not counted as a cycle
    }

    @Test func rp03DeviceOnlyRecordsAreContextNotCycles() {
        let w = ReplayBuilder.window(uploads: [upload("d", uploaded: 30, loop: nil, device: "synthetic-uploader", hasLoop: false)], in: hour)
        #expect(w.cycles.isEmpty)
        #expect(w.deviceOnly.map(\.sourceID) == ["d"])
    }

    @Test func staleRepeatWithANewFailureIsShownAtItsUploadTime() {
        let w = ReplayBuilder.window(uploads: [
            upload("ok", uploaded: 5.3, loop: 5), upload("stale", uploaded: 20.2, loop: 5, failure: "Synthetic stale failure"),
        ], in: hour)
        #expect(w.cycles.map(\.anchor.sourceID) == ["ok", "stale"])
        #expect(w.cycles[0].alternates.isEmpty)
        let stale = w.cycles[1]
        #expect(stale.anchor.kind == .uploadOnly)
        #expect(stale.anchor.anchorAt == at(20.2))
        #expect(stale.flags == [.repeatsEarlierCycleTime])
        #expect(stale.repeatedCycleAt == at(5))
        #expect(w.reportedCycleCount == 1)
    }

    @Test func repeatedSameFailureIsADuplicateNotANewEvent() {
        let w = ReplayBuilder.window(uploads: [
            upload("a", uploaded: 5.3, loop: 5, failure: "Synthetic failure"),
            upload("b", uploaded: 6.0, loop: 5, failure: "Synthetic failure"),
        ], in: hour)
        #expect(w.cycles.count == 1)
        #expect(w.cycles[0].alternates.map(\.sourceID) == ["b"])
    }

    @Test func uploadLongBeforeItsCycleTimeIsFlagged() {
        let w = ReplayBuilder.window(uploads: [upload("early", uploaded: 3, loop: 5)], in: hour)
        #expect(w.cycles[0].flags == [.uploadedBeforeCycleTime])
        let fine = ReplayBuilder.window(uploads: [upload("ok", uploaded: 4.5, loop: 5)], in: hour)
        #expect(fine.cycles[0].flags.isEmpty) // within the tolerance
    }

    @Test func anchorsOutsideTheIntervalAreLeftOutButStillGroup() {
        // The cycle at 23:58 the day before is uploaded twice, the second time inside the hour.
        let w = ReplayBuilder.window(uploads: [
            upload("before", uploaded: -1.8, loop: -2), upload("late copy", uploaded: 0.5, loop: -2),
            upload("in", uploaded: 59.5, loop: 59.9), upload("next hour", uploaded: 60.2, loop: 60),
        ], in: hour)
        #expect(w.cycles.map(\.anchor.sourceID) == ["in"])
    }

    @Test func orderDoesNotDependOnInput() {
        let uploads = [
            upload("a", uploaded: 5.3, loop: 5), upload("b", uploaded: 5.8, loop: 5),
            upload("c", uploaded: 5.4, loop: 5, device: "loop://synthetic-b"), upload("u", uploaded: 5, loop: nil),
            upload("x", uploaded: 10.3, loop: 10, device: nil), upload("s", uploaded: 20, loop: 5, failure: "Synthetic"),
        ]
        let expected = ReplayBuilder.window(uploads: uploads, in: hour)
        var rng = SplitMix64(seed: 7)
        for _ in 0..<20 {
            #expect(ReplayBuilder.window(uploads: uploads.shuffled(using: &rng), in: hour) == expected)
        }
        // At one instant a reported cycle comes before an upload-only record.
        #expect(expected.cycles.map(\.anchor.sourceID) == ["a", "c", "u", "x", "s"])
    }

    @Test func rp04NegativeIOBAndUnknownValuesAreKept() {
        let u = upload("a", uploaded: 5.2, loop: 5, iob: -0.4, iobAt: at(5), cob: nil, suspended: false)
        let other = upload("b", uploaded: 5.2, loop: 5, device: "loop://synthetic-b", iob: 0.3)
        let w = ReplayBuilder.window(uploads: [u, other], in: hour)
        let t = w.cycles[0].original
        #expect(t.iob == -0.4)
        #expect(t.cob == nil && t.cobTime == nil)
        #expect(t.suspended == false)
        #expect(w.cycles[1].original.suspended == nil)
        #expect(t.iobTime == ReplayFieldTime(at: at(5), basis: .reported))
        #expect(w.cycles[1].original.iobTime == ReplayFieldTime(at: at(5.2), basis: .uploadTimeFallback))
    }

    @Test func valueTimedAfterTheAnchorIsLaterReported() {
        let t = ReplayTelemetry(sourceID: "c", uploadedAt: at(30.3), hasLoop: true, loopAt: at(30), cob: 20, cobAt: at(31.5))
        #expect(t.cobTime?.isAfter(at(30)) == true)
        #expect(t.cobTime?.isAfter(at(32)) == false)
    }
}

@Suite("Cycle replay: reading, forecast and days (ADR 0017)")
struct ReplayContextTests {
    @Test func rp07ReadingAtTheAnchorIsTheOneBeforeItNeverAfter() {
        let samples = [sample("a", 0, 95), sample("b", 4, 100), sample("c", 9, 110)]
        let r = ReplayBuilder.anchorReading(at: at(5), in: samples)
        #expect(r?.sample.id == "b")
        #expect(r?.sample.glucose.mgdL == 100)
        #expect(r?.age == 60)
        #expect(r?.freshness == .current)
        #expect(ReplayBuilder.anchorReading(at: at(4), in: samples)?.sample.id == "b") // at the anchor counts
        #expect(ReplayBuilder.anchorReading(at: at(-1), in: samples) == nil) // only later readings
    }

    @Test func oldReadingIsLabelledOrLeftOut() {
        let samples = [sample("old", 0, 100)]
        #expect(ReplayBuilder.anchorReading(at: at(20), in: samples)?.freshness == .stale)
        #expect(ReplayBuilder.anchorReading(at: at(60), in: samples)?.age == 3600)
        #expect(ReplayBuilder.anchorReading(at: at(61), in: samples) == nil)
        #expect(ReplayBuilder.anchorReading(at: at(5), in: []) == nil)
    }

    @Test func rp05ForecastIsReadFromItsOwnStartNotTheCycleTime() throws {
        // Cycle at 00:30, forecast starting 00:31, 5 minutes apart.
        let f = try ReplayBuilder.forecast(sourceID: "c", startAt: at(31), interval: 300,
                                           valuesMgdL: [150, 152, 155, 157, 158], intervalIsAssumed: true).get()
        #expect(f.value(at: at(31)) == 150)
        #expect(f.value(at: at(46)) == 157) // cycle + 16 min is the fourth point
        #expect(f.value(at: at(33.5)) == 151) // linear between points
        #expect(f.value(at: at(30)) == nil) // before its start
        #expect(f.value(at: at(52)) == nil) // after its last point: no extrapolation
        #expect(f.endAt == at(51))
        #expect(f.intervalIsAssumed)
    }

    @Test func rp06BadForecastsAreRejectedWhole() {
        let ok = ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: 300, valuesMgdL: [100, 101], intervalIsAssumed: true)
        #expect((try? ok.get()) != nil)
        #expect(ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: 300, valuesMgdL: [100, .nan, 102], intervalIsAssumed: true)
            == .failure(.valueNotFinite(index: 1)))
        #expect(ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: 300, valuesMgdL: [100, .infinity], intervalIsAssumed: true)
            == .failure(.valueNotFinite(index: 1)))
        #expect(ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: 0, valuesMgdL: [100], intervalIsAssumed: true)
            == .failure(.invalidInterval))
        #expect(ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: .nan, valuesMgdL: [100], intervalIsAssumed: true)
            == .failure(.invalidInterval))
        #expect(ReplayBuilder.forecast(sourceID: "c", startAt: t0, interval: 300, valuesMgdL: [], intervalIsAssumed: true)
            == .failure(.noValues))
    }

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func rp13LocalDaysFollowDaylightSaving() {
        let berlin = calendar("Europe/Berlin")
        // 29 March 2026: clocks go forward, 23 hours. 25 October 2026: back, 25 hours.
        let spring = ReplayBuilder.day(containing: iso("2026-03-29T12:00:00Z"), calendar: berlin)
        #expect(spring.start == iso("2026-03-28T23:00:00Z"))
        #expect(spring.duration == 23 * 3600)
        let fall = ReplayBuilder.day(containing: iso("2026-10-25T12:00:00Z"), calendar: berlin)
        #expect(fall.start == iso("2026-10-24T22:00:00Z"))
        #expect(fall.duration == 25 * 3600)
        let utc = ReplayBuilder.day(containing: t0, calendar: calendar("UTC"))
        #expect(utc.start == t0 && utc.duration == 86_400)
    }

    @Test func rp13AnAnchorAtMidnightBelongsToOneDayOnly() {
        let berlin = calendar("Europe/Berlin")
        let midnight = iso("2026-03-28T23:00:00Z") // 00:00 local on 29 March
        let before = ReplayBuilder.day(containing: midnight.addingTimeInterval(-1), calendar: berlin)
        let after = ReplayBuilder.day(containing: midnight, calendar: berlin)
        let u = ReplayTelemetry(sourceID: "m", uploadedAt: midnight.addingTimeInterval(20), device: "loop://synthetic-a",
                                hasLoop: true, loopAt: midnight)
        #expect(ReplayBuilder.window(uploads: [u], in: before).cycles.isEmpty)
        #expect(ReplayBuilder.window(uploads: [u], in: after).cycles.map(\.id) == ["m"])
        // UTC midnight is 01:00 in Berlin in winter: the same local day as the hour before it.
        #expect(ReplayBuilder.day(containing: t0, calendar: berlin) == ReplayBuilder.day(containing: t0.addingTimeInterval(-1800), calendar: berlin))
    }

    @Test func uploadIntervalWidensByTheMargin() {
        let day = ReplayBuilder.day(containing: t0, calendar: calendar("UTC"))
        let read = ReplayBuilder.uploadInterval(for: day)
        #expect(read.start == t0.addingTimeInterval(-ReplayBuilder.uploadMargin))
        #expect(read.end == day.end.addingTimeInterval(ReplayBuilder.uploadMargin))
    }
}
