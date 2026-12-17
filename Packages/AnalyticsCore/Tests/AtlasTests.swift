import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// Rules of ADR 0014. Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z, a Thursday
private func at(_ day: Int, _ hour: Double) -> Date { t0.addingTimeInterval((Double(day) * 24 + hour) * 3600) }
private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}
private func hill(_ hour: Double, at centre: Double, height: Double, width: Double = 1.2) -> Double {
    let d = (hour - centre) / width
    return height * exp(-0.5 * d * d)
}
private func distance(_ a: AtlasPoint, _ b: AtlasPoint) -> Double {
    let dx = a.x - b.x, dy = a.y - b.y
    return (dx * dx + dy * dy).squareRoot()
}

/// Made-up days in UTC. `glucose` gets the day and the hour with its fraction, and gives nil for no reading.
private struct Scene {
    var days = 30
    /// Hours of the day after the last one, which is today.
    var extraHours = 12.0
    var zone = "UTC"
    var isReversed = false
    var carbs: [CarbRecord] = []
    var boluses: [BolusRecord] = []
    var unquantified: [UnquantifiedBolus] = []
    var glucose: (Int, Double) -> Double?

    var report: AtlasReport {
        let window = HalfOpenDateInterval(start: t0, end: at(days, extraHours))!
        var samples: [GlucoseSample] = []
        for i in 0...(days * 288 + Int(extraHours * 12)) {
            guard let v = glucose(i / 288, Double(i % 288) / 12) else { continue }
            samples.append(GlucoseSample(id: "r\(i)", measuredAt: t0.addingTimeInterval(Double(i) * 300), glucose: GlucoseValue(mgdL: v),
                                         trend: .flat, source: "test"))
        }
        if isReversed { samples.reverse() }
        let profile = TherapyProfile(name: "test", startAt: at(-10, 0), timeZone: TimeZone(identifier: "UTC"),
                                     basal: [ScheduleEntry(startSeconds: 0, value: 1)], targets: [])
        let activity = stride(from: 0.0, through: window.duration, by: 1200).map { LoopActivity(at: t0.addingTimeInterval($0)) }
        let inputs = InsulinInputs(log: TreatmentLog(boluses: boluses, carbs: carbs, unquantifiedBoluses: unquantified),
                                   profiles: ProfileHistory([profile]), activity: activity, covered: window)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return AtlasReport(timeline: GlucoseTimeline(samples: samples, interval: window),
                           basal: BasalReconstruction(inputs: inputs, interval: window), inputs: inputs, interval: window, calendar: calendar)
    }
}

/// Three kinds of days that take turns, with a little noise: flat, a rise in the evening, a rise in the morning.
private func planted(_ day: Int, _ hour: Double) -> Double {
    var rng = SplitMix64(seed: UInt64(day) * 1000 + UInt64((hour * 12).rounded()))
    let base = 120 + (rng.nextUnit() - 0.5) * 12
    switch day % 3 {
    case 1: return base + hill(hour, at: 20, height: 110, width: 2)
    case 2: return base + hill(hour, at: 8, height: 110, width: 2)
    default: return base
    }
}

@Suite("Atlas (ADR 0014)")
struct AtlasTests {
    @Test func plantedKindsFindEachOther() throws {
        let r = Scene(days: 45, glucose: { planted($0, $1) }).report
        #expect(r.entries.count == 45)
        for (i, e) in r.entries.enumerated() {
            #expect(e.closest.count == 3)
            for m in e.closest {
                let other = try #require(r.entries.firstIndex { $0.id == m.id })
                #expect(other != i)
                #expect(other % 3 == i % 3)
            }
        }
        // On the map the kinds are further apart than they are wide.
        let points = try #require(r.map).points
        var centres: [AtlasPoint] = []
        for kind in 0..<3 {
            let own = points.enumerated().filter { $0.offset % 3 == kind }.map { $0.element }
            let x = own.reduce(0.0) { $0 + $1.x }, y = own.reduce(0.0) { $0 + $1.y }
            centres.append(AtlasPoint(x: x / Double(own.count), y: y / Double(own.count)))
        }
        for (i, p) in points.enumerated() {
            let own = distance(p, centres[i % 3])
            #expect(own < distance(p, centres[(i + 1) % 3]) / 2)
            #expect(own < distance(p, centres[(i + 2) % 3]) / 2)
            #expect(p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1)
        }
    }

    @Test func noiseHasNoOddDays() {
        let r = Scene(days: 60, glucose: { planted($0 * 3, $1) }).report
        #expect(r.entries.filter { $0.isUnlikeOthers }.count <= 3)
    }

    @Test func anOddDayIsMarked() {
        let r = Scene(glucose: { day, hour in day == 17 ? 260 - hour * 3 : planted(day, hour) }).report
        #expect(r.entries[17].isUnlikeOthers)
        #expect(r.entries.filter { $0.isUnlikeOthers }.count == 1)
    }

    @Test func anHourLaterIsStillAlike() throws {
        func slots(_ centre: Double) -> [Double?] { (0..<48).map { 110 + hill(Double($0) / 2, at: centre, height: 100) } }
        let same = try #require(AtlasReport.glucoseDifference(slots(8), slots(9)))
        let late = try #require(AtlasReport.glucoseDifference(slots(8), slots(12)))
        #expect(near(AtlasReport.glucoseDifference(slots(8), slots(8)), 0))
        #expect(near(AtlasReport.glucoseDifference(slots(9), slots(8)), same))
        #expect(late > 5)
        #expect(late > same * 4)
    }

    @Test func missingHalfHoursAreLeftOut() {
        var a = [Double?](repeating: 100, count: 48)
        let b = [Double?](repeating: 130, count: 48)
        for i in 10..<20 { a[i] = nil }
        #expect(near(AtlasReport.glucoseDifference(a, b), 30))
        #expect(AtlasReport.glucoseDifference([Double?](repeating: nil, count: 48), b) == nil)
    }

    @Test func aGapIsNotADifference() {
        // The same day twice, once without its breakfast rise.
        let full: [Double?] = (0..<48).map { 110 + hill(Double($0) / 2, at: 9, height: 100) }
        var gap = full
        for i in 17..<21 { gap[i] = nil }
        #expect(near(AtlasReport.glucoseDifference(full, gap), 0))
        // Every second half hour missing: still compared.
        let sparse: [Double?] = (0..<48).map { $0 % 2 == 0 ? 130 : nil }
        #expect(near(AtlasReport.glucoseDifference([Double?](repeating: 100, count: 48), sparse), 30))
    }

    @Test func timeAndAmountOfCarbsCount() {
        // 24 g at 10:00 or at 12:00: the sums differ by 24 g for two of 24 hours.
        let early: [Double] = (0..<24).map { $0 >= 10 ? 24 : 0 }
        let late: [Double] = (0..<24).map { $0 >= 12 ? 24 : 0 }
        #expect(near(AtlasReport.meanDifference(early, late), 2))
        #expect(AtlasReport.meanDifference(nil, late) == nil)
    }

    @Test func anUnknownPartIsLeftOutOfThatPair() {
        let glucose: [[Double?]] = [[0, 10, 20], [10, 0, 10], [20, 10, 0]]
        let carbs: [[Double?]] = [[0, 4, nil], [4, 0, nil], [nil, nil, 0]]
        let d = AtlasReport.combined([(values: glucose, weight: 0.6), (values: carbs, weight: 0.2)])
        #expect(near(d[0][1], 1))
        #expect(near(d[0][2], 2))
        #expect(near(d[2][1], 1))
    }

    @Test func daysNeedReadingsAndMustBeOver() {
        // Day 5 has readings for 12 of 24 hours. Today is not over.
        let r = Scene(glucose: { day, hour in day == 5 && hour >= 12 ? nil : planted(day, hour) }).report
        #expect(r.entries.count == 29)
        #expect(r.leftOutCount == 1)
        #expect(r.entries.last?.id == at(29, 0))
        // Days before the first reading are not "left out".
        let later = Scene(glucose: { day, hour in day < 10 ? nil : planted(day, hour) }).report
        #expect(later.entries.count == 20)
        #expect(later.leftOutCount == 0)
        #expect(later.map == nil)
        #expect(later.entries.first?.closest.count == 3)
    }

    @Test func fewDaysGiveNoMapAndNoClosestDays() {
        let r = Scene(days: 13, glucose: { planted($0, $1) }).report
        #expect(r.entries.count == 13)
        #expect(r.map == nil)
        #expect(r.entries.allSatisfy { $0.closest.isEmpty && $0.position == nil && !$0.isUnlikeOthers })
        #expect(Scene(glucose: { _, _ in nil }).report.entries.isEmpty)
    }

    @Test func oneDayIsDescribed() throws {
        let r = Scene(carbs: [CarbRecord(id: "c", at: at(3, 8), grams: 30, absorptionMinutes: nil)],
                      boluses: [BolusRecord(id: "b", at: at(3, 8.5), units: 3, kind: .manual)],
                      unquantified: [UnquantifiedBolus(id: "u", at: at(7, 1))],
                      glucose: { day, hour in
                          if day == 4, hour >= 2, hour < 3 { return 60 }
                          return hour < 12 ? 100 : 200
                      }).report
        let day = r.entries[3].day
        #expect(day.isWeekend) // 4 January 2026 is a Sunday.
        #expect(!r.entries[4].day.isWeekend)
        #expect(day.glucoseMgdL.count == 48)
        #expect(near(day.glucoseMgdL[4], 100))
        #expect(near(day.glucoseMgdL[30], 200))
        #expect(near(day.meanMgdL, 150, 0.5))
        #expect(near(day.inRangePercent, 50, 0.5))
        let carbs = try #require(day.carbsByHour), insulin = try #require(day.insulinByHour)
        #expect(carbs[7] == 0 && carbs[8] == 30 && carbs[23] == 30)
        #expect(near(insulin[7], 0) && near(insulin[8], 3) && near(insulin[23], 3))
        #expect(day.nightAfter?.wasLow == true)
        #expect(near(day.nightAfter?.lowestMgdL, 60))
        #expect(near(day.nightAfterMgdL[0], 100, 5))
        #expect(r.entries[4].day.nightAfter?.wasLow == false)
        // No entry is not 0 g, and a bolus without an amount leaves insulin unknown.
        #expect(r.entries[5].day.carbsByHour == nil)
        #expect(r.entries[7].day.insulinByHour == nil)
    }

    @Test func aNightThatIsNotOverIsUnknown() {
        let r = Scene(extraHours: 3, glucose: { planted($0, $1) }).report
        #expect(r.entries.count == 30)
        #expect(r.entries[29].day.nightAfter == nil)
        #expect(r.entries[28].day.nightAfter != nil)
    }

    @Test func clockChangesKeepTheClockTime() {
        // New York skips 02:00 to 03:00 on 8 March 2026.
        let r = Scene(days: 75, zone: "America/New_York", glucose: { planted($0, $1) }).report
        let short = r.entries.filter { $0.day.interval.duration < 86_000 }
        #expect(short.count == 1)
        guard let slots = short.first?.day.glucoseMgdL else { return }
        #expect(slots[3] != nil && slots[4] == nil && slots[5] == nil && slots[6] != nil)
    }

    @Test func theSameDaysGiveTheSameMap() throws {
        let a = try #require(Scene(glucose: { planted($0, $1) }).report.map)
        let b = try #require(Scene(isReversed: true, glucose: { planted($0, $1) }).report.map)
        #expect(a.points == b.points)
        #expect(a.contours.map { $0.level } == AtlasMap.levels)
    }

    @Test func aFlatPatternIsDrawnExactly() {
        // The distances of a 5 by 6 grid fit on a plane.
        let grid = (0..<30).map { AtlasPoint(x: Double($0 % 5), y: Double($0 / 5)) }
        let distances = grid.map { a in grid.map { b in distance(a, b) } }
        #expect(AtlasMap(distances: distances, orientation: grid.map { $0.x }).stress < 0.02)
        // Days that are all the same fall on one spot.
        let zero = [[Double]](repeating: [Double](repeating: 0, count: 30), count: 30)
        let same = AtlasMap(distances: zero, orientation: [Double](repeating: 1, count: 30))
        #expect(same.points.allSatisfy { near($0.x, 0.5) && near($0.y, 0.5) })
    }

    @Test func heightLinesGoRoundAHill() {
        let centre = AtlasPoint(x: 0.5, y: 0.5)
        let grid = (0..<41).map { r in
            (0..<41).map { c in 1 - 2 * distance(AtlasPoint(x: Double(c) / 40, y: Double(r) / 40), centre) }
        }
        // The level 0.5 of this cone is a circle with radius 0.25.
        let line = AtlasMap.segments(grid, level: 0.5)
        #expect(line.count > 40)
        #expect(line.allSatisfy { near(distance($0.from, centre), 0.25, 0.005) })
        #expect(AtlasMap.segments(grid, level: 2).isEmpty)
    }
}
