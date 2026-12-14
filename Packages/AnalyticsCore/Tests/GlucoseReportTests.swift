import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Golden tests for spec §7 (G01–G06, T01, T02) and the Phase 2 report metrics. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

private func at(_ minute: Double, from base: Date = t0) -> Date { base.addingTimeInterval(minute * 60) }

private func reading(_ date: Date, _ mgdL: Double, id: String? = nil) -> GlucoseSample {
    GlucoseSample(id: id ?? "r\(Int(date.timeIntervalSince1970))", measuredAt: date,
                  glucose: GlucoseValue(mgdL: mgdL), trend: .flat, source: "test")
}

/// Readings every `step` minutes from `start` through `end` (both included).
private func series(from start: Date, to end: Date, step: Double = 5, value: (Date) -> Double) -> [GlucoseSample] {
    var out: [GlucoseSample] = []
    var t = start
    while t <= end {
        out.append(reading(t, value(t)))
        t = t.addingTimeInterval(step * 60)
    }
    return out
}

private func interval(_ start: Date, _ end: Date) -> HalfOpenDateInterval { HalfOpenDateInterval(start: start, end: end)! }

private func report(_ samples: [GlucoseSample], _ i: HalfOpenDateInterval, inRange: UserRange? = nil, tight: UserRange? = nil) -> GlucoseReport {
    GlucoseReport(timeline: GlucoseTimeline(samples: samples, interval: i), inRange: inRange, tightRange: tight)
}

private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}

private func calendar(_ id: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: id)!
    return c
}

/// Fixtures live in `Tests/Fixtures` at the repository root.
private struct Fixture: Decodable {
    struct Window: Decodable { let start: Date; let end: Date }
    struct Entry: Decodable { let date: Date; let sgv: Double }
    let synthetic: Bool
    let window: Window?
    let expected: [String: Double]
    let entries: [Entry]

    static func load(_ name: String) throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/\(name)"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Fixture.self, from: data)
    }

    var samples: [GlucoseSample] { entries.map { reading($0.date, $0.sgv) } }
}

@Suite("Golden glucose metrics (spec §7)")
struct GoldenGlucoseTests {
    @Test func g01ConstantHundred() throws {
        let f = try Fixture.load("constant-100-60min.json")
        #expect(f.synthetic)
        let r = report(f.samples, interval(t0, at(60)))
        #expect(near(r.mean?.mgdL, 100))
        #expect(near(r.sdMgdL, 0))
        #expect(near(r.bandPercent(.inRange), 100))
        #expect(near(r.coveragePercent, 100))
        #expect(near(r.cvPercent, 0))
    }

    @Test func g02LinearRamp() throws {
        let f = try Fixture.load("g02-linear-60-80-10min.json")
        let r = report(f.samples, interval(f.window!.start, f.window!.end))
        #expect(near(r.mean?.mgdL, f.expected["meanMgdL"]!))
        #expect(near(r.sdMgdL, (100.0 / 3).squareRoot(), 1e-9))
        #expect(near(r.sdMgdL, 5.7735, 1e-4))
        #expect(near(r.bandDurations[.low], 5 * 60))
        #expect(near(r.bandDurations[.inRange], 5 * 60))
        #expect(near(r.bandDurations[.veryLow], 0))
        #expect(near(r.coveragePercent, 100))
        #expect(r.readingCount == 2)
    }

    @Test func g03GapIsNotBridged() throws {
        let f = try Fixture.load("g03-gap-30min.json")
        let r = report(f.samples, interval(f.window!.start, f.window!.end))
        #expect(near(r.observedDuration, 60 * 60))
        #expect(near(r.missingDuration, 30 * 60))
        #expect(near(r.coveragePercent, 200.0 / 3))
        #expect(near(r.bandPercent(.inRange), 50))
        #expect(near(r.bandPercent(.high), 50))
        #expect(near(r.mean?.mgdL, 150))
        #expect(r.readingCount == 13)
        #expect(r.isLowConfidence)
    }

    @Test(arguments: [(54.0, GlucoseBand.low), (70, .inRange), (180, .inRange), (250, .high),
                      (53.9, .veryLow), (69.9, .low), (180.1, .high), (250.1, .veryHigh)])
    func g04ThresholdsAreConsistent(value: Double, band: GlucoseBand) {
        let r = report(series(from: t0, to: at(30)) { _ in value }, interval(t0, at(30)))
        #expect(near(r.bandPercent(band), 100))
        #expect(GlucoseBand.classify(GlucoseValue(mgdL: value)) == band)
        let sum = GlucoseBand.allCases.reduce(0.0) { $0 + (r.bandDurations[$1] ?? 0) }
        #expect(near(sum, r.observedDuration))
    }

    @Test func g04BandsSumAcrossCrossings() {
        // A zig-zag across every threshold: band times add up to the observed time.
        let values: [Double] = [40, 300, 60, 200, 54, 250, 70, 180, 45]
        let samples = values.enumerated().map { reading(at(Double($0.offset) * 5), $0.element) }
        let r = report(samples, interval(t0, at(40)))
        let sum = GlucoseBand.allCases.reduce(0.0) { $0 + (r.bandDurations[$1] ?? 0) }
        #expect(near(sum, 40 * 60, 1e-6))
        let pct = GlucoseBand.allCases.compactMap { r.bandPercent($0) }.reduce(0, +)
        #expect(near(pct, 100, 1e-9))
    }

    @Test func g05NoSamplesIsUnavailable() {
        let r = report([], interval(t0, at(60)))
        #expect(r.mean == nil)
        #expect(r.sdMgdL == nil)
        #expect(r.cvPercent == nil)
        #expect(r.bandPercent(.inRange) == nil)
        #expect(r.gmi == .unavailable(.noData))
        #expect(r.hasObservations == false)
    }

    @Test func g05OneIsolatedSampleIsUnavailable() {
        let r = report([reading(at(10), 120)], interval(t0, at(60)))
        #expect(r.readingCount == 1)
        #expect(r.observedDuration == 0)
        #expect(r.mean == nil)
        #expect(r.bandPercent(.inRange) == nil)
        #expect(near(r.coveragePercent, 0))
    }

    @Test func g06GMIFormula() {
        let g = GlucoseReport.gmi(meanMgdL: 150)
        #expect(near(g, 6.898, 1e-12))
        #expect(String(format: "%.1f", g) == "6.9")
    }

    @Test func g06GMIEligibility() {
        let end = at(14 * 1440)
        let full = series(from: t0, to: end) { _ in 150 }
        let r = report(full, interval(t0, end))
        #expect(near(r.gmi.value, 6.898, 1e-9))

        let week = report(full, interval(at(7 * 1440), end))
        #expect(week.gmi == .unavailable(.windowTooShort))

        // Every other hour missing: 50% coverage.
        let sparse = full.filter { Int($0.measuredAt.timeIntervalSince(t0) / 3600) % 2 == 0 }
        let low = report(sparse, interval(t0, end))
        #expect(low.gmi == .unavailable(.lowCoverage))
        #expect(low.mean != nil)
    }
}

@Suite("Timeline and user ranges")
struct GlucoseTimelineTests {
    @Test func duplicatesKeepLowestIDAndAreCounted() {
        let a = reading(at(0), 100, id: "b")
        let b = reading(at(0), 300, id: "a")
        let c = reading(at(5), 100, id: "c")
        let t = GlucoseTimeline(samples: [a, c, b], interval: interval(t0, at(5)))
        #expect(t.duplicateCount == 1)
        #expect(t.readingCount == 1)
        #expect(near(t.pieces.first?.startMgdL, 300)) // "a" sorts before "b"
    }

    @Test func clipsWithoutExtrapolating() {
        // Readings at 0 and 10 min; the window [5, 20) gets 5 min observed, the rest missing.
        let r = report([reading(at(0), 100), reading(at(10), 120)], interval(at(5), at(20)))
        #expect(near(r.observedDuration, 5 * 60))
        #expect(near(r.mean?.mgdL, 115))
        #expect(r.readingCount == 1)
    }

    @Test func userRangesAreSeparateFromStandardBands() {
        let ramp = [reading(at(0), 100), reading(at(5), 150), reading(at(10), 200)]
        let r = report(ramp, interval(t0, at(10)),
                       inRange: UserRange.defaultInRange, tight: UserRange(lower: .init(mgdL: 70), upper: .init(mgdL: 140)))
        #expect(near(r.inRange?.percent, 80))
        #expect(near(r.tightRange?.percent, 40))
        #expect(near(r.bandPercent(.inRange), 80))
        #expect(report([], interval(t0, at(10)), inRange: .defaultInRange).inRange?.percent == nil)
    }

    @Test func valueAtReadsTheLineAndNotTheGap() {
        let t = GlucoseTimeline(samples: [reading(at(0), 100), reading(at(10), 200), reading(at(40), 50)],
                                interval: interval(t0, at(60)))
        #expect(near(t.value(at: at(5)), 150))
        #expect(near(t.value(at: at(10)), 200))
        #expect(t.value(at: at(20)) == nil)
        #expect(t.value(at: at(-1)) == nil)
    }

    @Test func comparisonDifferences() {
        let i = interval(t0, at(60))
        let now = report(series(from: t0, to: at(60)) { _ in 100 }, i, inRange: .defaultInRange)
        let before = report(series(from: t0, to: at(60)) { _ in 200 }, i, inRange: .defaultInRange)
        let c = GlucoseReportComparison(current: now, previous: before)
        #expect(near(c.bandDifference(.inRange), 100))
        #expect(near(c.bandDifference(.high), -100))
        #expect(near(c.inRangeDifference, 100))
        #expect(near(c.meanDifferenceMgdL, -100))
        #expect(near(c.coverageDifference, 0))
        let empty = GlucoseReportComparison(current: now, previous: report([], i))
        #expect(empty.bandDifference(.inRange) == nil)
        #expect(empty.meanDifferenceMgdL == nil)
    }
}

@Suite("Report windows and time (T01, T02)")
struct ReportWindowTests {
    let london = calendar("Europe/London")

    private func londonDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        london.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func t01DSTDaysAre23And25Hours() {
        let spring = londonDate(2026, 3, 29, 12)
        let autumn = londonDate(2026, 10, 25, 12)
        let springDay: TimeInterval = ReportWindow.days(from: spring, through: spring, now: .distantFuture, calendar: london)?.duration ?? -1
        let autumnDay: TimeInterval = ReportWindow.days(from: autumn, through: autumn, now: .distantFuture, calendar: london)?.duration ?? -1
        #expect(springDay == TimeInterval(23 * 3600))
        #expect(autumnDay == TimeInterval(25 * 3600))
        #expect(ReportWindow.last(1, now: spring, calendar: london).duration == 23 * 3600)
        #expect(ReportWindow.last(1, now: autumn, calendar: london).duration == 25 * 3600)
        let days = ReportWindow.localDays(in: interval(londonDate(2026, 3, 28), londonDate(2026, 3, 31)), calendar: london)
        let durations: [TimeInterval] = days.map(\.duration)
        let expected: [TimeInterval] = [86_400, 82_800, 86_400]
        #expect(durations == expected)
    }

    @Test func t01CoverageUsesElapsedTime() {
        let day = ReportWindow.days(from: londonDate(2026, 3, 29), through: londonDate(2026, 3, 29), now: .distantFuture, calendar: london)!
        let r = report(series(from: day.start, to: day.end) { _ in 120 }, day)
        #expect(near(r.requestedDuration, 23 * 3600))
        #expect(near(r.coveragePercent, 100))
        #expect(r.readingCount == 23 * 12)
    }

    @Test func t02EventAtEndBelongsToNextInterval() {
        let first = interval(t0, at(60))
        let next = interval(at(60), at(120))
        let samples = series(from: t0, to: at(120)) { _ in 100 }
        #expect(report(samples, first).readingCount == 12)
        #expect(report(samples, next).readingCount == 12)
        #expect(first.contains(at(60)) == false)
        #expect(next.contains(at(60)))
    }

    @Test func t02OvernightWindowCrossesMidnight() {
        let utc = calendar("UTC")
        let days = ReportWindow.localDays(in: interval(at(22 * 60), at(30 * 60)), calendar: utc)
        #expect(days.count == 2)
        #expect(days[0].duration == 2 * 3600)
        #expect(days[1].start == at(24 * 60))
    }

    @Test func customAndPreviousWindows() {
        let utc = calendar("UTC")
        let now = at(10 * 1440 + 600) // day 10, 10:00
        let w = ReportWindow.days(from: at(2 * 1440 + 300), through: at(4 * 1440), now: now, calendar: utc)!
        #expect(w.start == at(2 * 1440))
        #expect(w.end == at(5 * 1440))
        let cut = ReportWindow.days(from: at(9 * 1440), through: at(12 * 1440), now: now, calendar: utc)!
        #expect(cut.end == now)
        #expect(ReportWindow.days(from: at(4 * 1440), through: at(2 * 1440), now: now, calendar: utc) == nil)
        let p = ReportWindow.previous(w)
        #expect(p.end == w.start)
        #expect(p.duration == w.duration)
        #expect(ReportPreset.allCases.map(\.days) == [1, 3, 7, 14, 30, 90])
        #expect(ReportWindow.last(14, now: now, calendar: utc).duration == 14 * 86_400)
    }
}

@Suite("AGP")
struct AGPTests {
    let utc = calendar("UTC")

    @Test func percentileType7() {
        let x: [Double] = [1, 2, 3, 4]
        #expect(near(AGP.percentile(x, 50), 2.5))
        #expect(near(AGP.percentile(x, 25), 1.75))
        #expect(near(AGP.percentile(x, 95), 3.85))
        #expect(near(AGP.percentile(x, 5), 1.15))
        #expect(near(AGP.percentile([7], 95), 7))
        #expect(AGP.percentile([], 50) == nil)
    }

    /// Day k (0-based) is constant 100 + 10k.
    private func days(_ n: Int, gapOnDay: Int? = nil) -> (GlucoseTimeline, HalfOpenDateInterval) {
        let i = interval(t0, at(Double(n) * 1440))
        var samples: [GlucoseSample] = []
        for k in 0..<n {
            let dayStart = at(Double(k) * 1440)
            samples += series(from: dayStart, to: dayStart.addingTimeInterval(86_400 - 300)) { _ in 100 + 10 * Double(k) }
        }
        if let g = gapOnDay {
            let from = at(Double(g) * 1440 + 120), to = at(Double(g) * 1440 + 150)
            samples.removeAll { $0.measuredAt > from && $0.measuredAt < to }
        }
        return (GlucoseTimeline(samples: samples, interval: i), i)
    }

    @Test func percentilesAcrossDays() {
        let (t, _) = days(5)
        let agp = AGP(timeline: t, calendar: utc)
        #expect(agp.bins.count == 288)
        let noon = agp.bins[144]
        #expect(noon.dayCount == 5)
        #expect(near(noon.p50, 120))
        #expect(near(noon.p25, 110))
        #expect(near(noon.p75, 130))
        #expect(near(noon.p5, 102))
        #expect(near(noon.p95, 138))
        #expect(agp.contributingDays == 5)
    }

    @Test func fewerThanFiveDaysHasNoPercentiles() {
        let (t, _) = days(4)
        let agp = AGP(timeline: t, calendar: utc)
        #expect(agp.bins[144].dayCount == 4)
        #expect(agp.bins[144].p50 == nil)
        #expect(agp.hasPercentiles == false)
    }

    @Test func gapsAreNotBridged() {
        let (t, _) = days(6, gapOnDay: 2)
        let agp = AGP(timeline: t, calendar: utc)
        // 02:00–02:30 on day 2 is a gap: bins 02:05..02:25 have one day fewer.
        #expect(agp.bins[24].dayCount == 6) // 02:00 is the last reading before the gap
        #expect(agp.bins[25].dayCount == 5)
        #expect(agp.bins[29].dayCount == 5)
        #expect(agp.bins[30].dayCount == 6)
    }

    @Test func dstSkippedAndRepeatedHours() {
        let london = calendar("Europe/London")
        let start = london.date(from: DateComponents(year: 2026, month: 3, day: 27))!
        let end = london.date(from: DateComponents(year: 2026, month: 4, day: 1))!
        let i = interval(start, end)
        let t = GlucoseTimeline(samples: series(from: start, to: end) { _ in 100 }, interval: i)
        let agp = AGP(timeline: t, calendar: london)
        #expect(agp.bins[0].dayCount == 5)
        #expect(agp.bins[12].dayCount == 4) // 01:00 does not exist on 29 March
        #expect(agp.bins[24].dayCount == 5)

        let aStart = london.date(from: DateComponents(year: 2026, month: 10, day: 23))!
        let aEnd = london.date(from: DateComponents(year: 2026, month: 10, day: 28))!
        let ai = interval(aStart, aEnd)
        let at2 = GlucoseTimeline(samples: series(from: aStart, to: aEnd) { _ in 100 }, interval: ai)
        let autumn = AGP(timeline: at2, calendar: london)
        #expect(autumn.bins[12].dayCount == 5) // 01:00 occurs twice on 25 October, counted once
    }
}

@Suite("Breakdowns")
struct BreakdownTests {
    let utc = calendar("UTC")

    @Test func hourlyDistribution() {
        let samples = series(from: at(60), to: at(120)) { _ in 100 } + series(from: at(300), to: at(360)) { _ in 200 }
        let h = HourlyDistribution(timeline: GlucoseTimeline(samples: samples, interval: interval(t0, at(1440))), calendar: utc)
        #expect(h.hours.count == 24)
        #expect(near(h.hours[1].percent(.inRange), 100))
        #expect(near(h.hours[1].observedDuration, 3600))
        #expect(near(h.hours[5].percent(.high), 100))
        #expect(h.hours[3].percent(.inRange) == nil)
    }

    @Test func hourlySplitsAPieceAtTheHour() {
        let samples = [reading(at(55), 100), reading(at(65), 200)]
        let h = HourlyDistribution(timeline: GlucoseTimeline(samples: samples, interval: interval(t0, at(120))), calendar: utc)
        #expect(near(h.hours[0].observedDuration, 300))
        #expect(near(h.hours[1].observedDuration, 300))
        #expect(near(h.hours[0].percent(.inRange), 100))
    }

    @Test func weekdaysAndWeekends() {
        // 2026-01-05 is a Monday; seven whole days.
        let monday = at(4 * 1440)
        let i = interval(monday, monday.addingTimeInterval(7 * 86_400))
        let samples = series(from: i.start, to: i.end) { date in
            utc.isDateInWeekend(date) ? 200 : 100
        }
        let split = WeekdayWeekendSplit(timeline: GlucoseTimeline(samples: samples, interval: i), calendar: utc)
        #expect(near(split.weekdays.requestedDuration, 5 * 86_400))
        #expect(near(split.weekends.requestedDuration, 2 * 86_400))
        #expect(near(split.weekends.mean?.mgdL, 200, 0.2))
        #expect(split.weekdays.bandPercent(.inRange).map { $0 > 99.9 } == true)
    }

    @Test func dailyTracesSplitAtGapsAndDays() {
        let samples = series(from: t0, to: at(60)) { _ in 100 } + series(from: at(120), to: at(1440 + 60)) { _ in 150 }
        let traces = DailyTrace.traces(GlucoseTimeline(samples: samples, interval: interval(t0, at(2 * 1440))), calendar: utc)
        #expect(traces.count == 2)
        #expect(traces[0].segments.count == 2)
        #expect(traces[0].segments[1].last?.minuteOfDay == 1440)
        #expect(traces[1].segments.first?.first?.minuteOfDay == 0)
    }
}

@Suite("CSV export")
struct CSVExportTests {
    @Test func quotingAndFormulaGuard() {
        #expect(CSVExport.encode(.text("=SUM(A1)")) == "'=SUM(A1)")
        #expect(CSVExport.encode(.text("@cmd")) == "'@cmd")
        #expect(CSVExport.encode(.text("a,b")) == "\"a,b\"")
        #expect(CSVExport.encode(.text("say \"hi\"")) == "\"say \"\"hi\"\"\"")
        #expect(CSVExport.encode(.text("line\r\nbreak")) == "\"line\r\nbreak\"")
        #expect(CSVExport.encode(.number(-0.5, decimals: 2)) == "-0.50")
        #expect(CSVExport.encode(.number(.nan, decimals: 2)) == "")
        #expect(CSVExport.table(header: ["a"], rows: [[.empty]]) == "a\r\n\r\n")
    }

    @Test func glucoseRowsAreInTheWindow() {
        let samples = series(from: t0, to: at(10)) { _ in 180.18 }
        let csv = CSVExport.glucose(samples, in: interval(t0, at(10)), timeZone: TimeZone(identifier: "Europe/Paris")!)
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.count == 3)
        #expect(lines[1] == "2026-01-01T00:00:00Z,2026-01-01T01:00:00+01:00,180,10.0,flat,test")
    }

    @Test func treatmentsAreNeverCalledDelivered() {
        let log = TreatmentLog(
            boluses: [BolusRecord(id: "b", at: at(5), units: 1.25, kind: .automatic),
                      BolusRecord(id: "late", at: at(90), units: 2, kind: .manual)],
            carbs: [CarbRecord(id: "c", at: at(1), grams: 30, absorptionMinutes: nil)],
            tempBasals: [TempBasalRecord(id: "t", start: at(2), rate: 0, durationMinutes: 30)],
            pumpEvents: [PumpEvent(id: "p", at: at(3), kind: .suspend)],
            overrides: [OverrideRecord(id: "o", start: at(4), durationMinutes: nil, name: "=Gym",
                                       targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 160))]
        )
        let csv = CSVExport.treatments(log, in: interval(t0, at(60)), timeZone: TimeZone(identifier: "UTC")!)
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.count == 6)
        #expect(lines[1].contains("carbs"))
        #expect(lines[2].contains("temp basal,,,0.000,30"))
        #expect(lines[5].contains("bolus, automatic") && lines[5].contains("1.25"))
        #expect(csv.contains("'=Gym"))
        #expect(!csv.lowercased().contains("delivered"))
        #expect(!csv.contains("late"))
    }

    @Test func summaryWritesUnavailableNotZero() {
        let r = report([], interval(t0, at(60)), inRange: .defaultInRange)
        let csv = CSVExport.summary(r, timeZone: TimeZone(identifier: "UTC")!, generatedAt: t0, isSynthetic: true)
        #expect(csv.contains("mean,unavailable,mg/dL"))
        #expect(csv.contains("standard_in_range,unavailable,%"))
        #expect(csv.contains("your_range,unavailable,%"))
        #expect(csv.contains("gmi,unavailable,%,No glucose readings."))
        #expect(csv.contains("synthetic demo data"))
        #expect(!csv.contains("http"))
    }
}
