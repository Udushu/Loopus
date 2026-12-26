import AnalyticsCore
import Domain
import Foundation
import NightscoutClient
import Observation

/// Demo states so every explicit UI state can be seen without a server.
enum DemoScenario: String, CaseIterable, Identifiable {
    case fresh
    case stale
    case noData
    case offline
    /// The newest reading is above the default "your range" (ADR 0006 status line).
    case high
    /// The newest reading is below the default "your range".
    case low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fresh: "Fresh data"
        case .stale: "Stale data"
        case .noData: "No data"
        case .offline: "Offline"
        case .high: "Above your range"
        case .low: "Below your range"
        }
    }
}

/// Holds synthetic demo data: no network access and no persistence of health data.
@MainActor
@Observable
final class DemoStore: LiveDataSource {
    var scenario: DemoScenario = .fresh

    private let generatedAt: Date
    private let baseSamples: [GlucoseSample]

    init(now: Date = Date()) {
        generatedAt = now
        scenario = LaunchOptions.initialScenario ?? .fresh
        // 24 h of synthetic 5-minute readings with one 40-minute gap, so the chart shows missing data.
        baseSamples = SyntheticCGMGenerator(seed: 42).generate(endingAt: now, hours: 24, gaps: [250..<258])
    }

    /// Samples visible under the current scenario.
    var samples: [GlucoseSample] {
        switch scenario {
        case .fresh, .offline:
            baseSamples
        case .stale:
            // Newest reading is 20 minutes older than "now".
            Array(baseSamples.dropLast(4))
        case .noData:
            []
        case .high:
            Self.ramped(baseSamples, toEndAt: 196, trend: .fortyFiveUp)
        case .low:
            Self.ramped(baseSamples, toEndAt: 63, trend: .fortyFiveDown)
        }
    }

    /// Bends the last 90 minutes so the newest reading ends at `target` mg/dL. Synthetic only.
    private static func ramped(_ samples: [GlucoseSample], toEndAt target: Double, trend: GlucoseTrend) -> [GlucoseSample] {
        guard let last = samples.last else { return samples }
        let count = min(18, samples.count)
        let offset = target - last.glucose.mgdL
        var result = Array(samples.dropLast(count))
        for (i, s) in samples.suffix(count).enumerated() {
            let k = Double(i + 1) / Double(count)
            result.append(GlucoseSample(id: s.id, measuredAt: s.measuredAt,
                                        glucose: GlucoseValue(mgdL: s.glucose.mgdL + offset * k),
                                        trend: trend, source: s.source))
        }
        return result
    }

    var forecast: [ForecastPoint] {
        [DemoScenario.fresh, .high, .low].contains(scenario) ? SyntheticForecast.generate(after: samples) : []
    }

    var connectionDescription: String {
        switch scenario {
        case .offline: "Offline (demo). Showing cached synthetic data."
        default: "Demo mode. Not connected to Nightscout."
        }
    }

    var isOffline: Bool { scenario == .offline }

    /// Synthetic treatments, shaped like Loop's uploads: a breakfast with carbs and a manual bolus,
    /// a later manual bolus, one bolus of unknown type, and automatic boluses. No data, no treatments.
    var treatments: TreatmentLog {
        guard scenario != .noData else { return .empty }
        let t = { (minutesAgo: Double) in self.generatedAt.addingTimeInterval(-minutesAgo * 60) }
        let auto = [140.0, 128, 118, 95, 80, 62, 48, 33, 12, 7, 300, 290, 276, 262, 600, 610, 1_000, 1_200]
            .enumerated()
            .map { BolusRecord(id: "demo-auto-\($0.offset)", at: t($0.element), units: [0.1, 0.15, 0.2, 0.35][$0.offset % 4], kind: .automatic) }
        return TreatmentLog(
            boluses: [
                BolusRecord(id: "demo-b1", at: t(153), units: 4.0, kind: .manual),
                BolusRecord(id: "demo-b2", at: t(21), units: 1.0, kind: .manual),
                BolusRecord(id: "demo-b3", at: t(446), units: 0.6, kind: .unknown),
                // One meal with three boluses: 28 minutes before it, with its carbs, and almost two hours after.
                BolusRecord(id: "demo-b5", at: t(929), units: 2.0, kind: .manual),
                BolusRecord(id: "demo-b4", at: t(905), units: 5.5, kind: .manual),
                BolusRecord(id: "demo-b6", at: t(784), units: 1.0, kind: .manual),
            ] + auto,
            carbs: [
                CarbRecord(id: "demo-c1", at: t(151), grams: 45, absorptionMinutes: 180, enteredAt: t(153.2)),
                CarbRecord(id: "demo-c2", at: t(901), grams: 60, absorptionMinutes: 240, enteredAt: t(905.2)),
                CarbRecord(id: "demo-c3", at: t(1_261), grams: 35, absorptionMinutes: 150),
            ],
            tempBasals: demoTempBasals,
            overrides: demoOverrides
        )
    }

    /// A synthetic profile: five basal rates and one correction range, in the device's time zone.
    var profile: TherapyProfile? {
        guard scenario != .noData else { return nil }
        return TherapyProfile(
            name: "Synthetic",
            startAt: generatedAt.addingTimeInterval(-9 * 86_400),
            timeZone: .current,
            basal: [(0, 0.8), (6, 1.05), (12, 0.9), (18, 1.1), (22, 0.85)]
                .map { ScheduleEntry(startSeconds: $0.0 * 3600, value: $0.1) },
            targets: [ScheduleEntry(startSeconds: 0, value: TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110)))],
            sensitivities: [ScheduleEntry(startSeconds: 0, value: GlucoseValue(mgdL: 63))],
            carbRatios: [ScheduleEntry(startSeconds: 0, value: 12), ScheduleEntry(startSeconds: 11 * 3600, value: 13)]
        )
    }

    /// Synthetic temp basals every 5 min for 25 h (a few at zero), and an override in the low state.
    private var demoTempBasals: [TempBasalRecord] {
        (0..<300).map { i in
            let minutesAgo = Double(i * 5 + 2)
            let wave = 0.95 + 0.75 * sin(Double(i) / 4.3) + 0.35 * sin(Double(i) / 1.7)
            let rate = i % 37 < 3 ? 0 : (max(0, min(2.6, wave)) * 20).rounded() / 20
            return TempBasalRecord(id: "demo-t\(i)", start: generatedAt.addingTimeInterval(-minutesAgo * 60), rate: rate, durationMinutes: 30)
        }
    }

    private var demoOverrides: [OverrideRecord] {
        guard scenario == .low else { return [] }
        return [OverrideRecord(id: "demo-o1", start: generatedAt.addingTimeInterval(-40 * 60), durationMinutes: 90,
                               name: "Exercise", targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 150))]
    }

    /// Synthetic report data: 89 older days (with a 2 h gap every 10 days, like a sensor change)
    /// followed by the last 24 h that Live shows, so a 1-day report matches the Live chart.
    /// Generated off the main actor on request; nothing is stored.
    var reportLoader: ReportLoader {
        let recent = samples
        let recentTreatments = treatments
        let generatedAt = generatedAt
        let recentProfile = profile
        let empty = scenario == .noData
        let inputs: @Sendable () -> InsulinInputs = {
            guard !empty else { return InsulinInputs(log: .empty, profiles: .empty, activity: [], covered: nil) }
            let older = Self.olderTreatments(before: generatedAt)
            let log = TreatmentLog(boluses: older.boluses + recentTreatments.boluses,
                                   carbs: older.carbs + recentTreatments.carbs,
                                   tempBasals: older.tempBasals + recentTreatments.tempBasals,
                                   overrides: older.overrides + recentTreatments.overrides,
                                   unquantifiedBoluses: older.unquantifiedBoluses,
                                   events: older.events)
            let start = generatedAt.addingTimeInterval(-Double(Self.reportDays + 2) * 86_400)
            let gap = Self.demoGap(before: generatedAt)
            let activity = stride(from: 0.0, through: generatedAt.timeIntervalSince(start), by: 600)
                .map { LoopActivity(at: start.addingTimeInterval($0)) }
                .filter { !gap.contains($0.at) }
            let older1 = TherapyProfile(name: "Synthetic, earlier", startAt: start, timeZone: .current,
                                        basal: [ScheduleEntry(startSeconds: 0, value: 0.75), ScheduleEntry(startSeconds: 6 * 3600, value: 0.95)],
                                        targets: [ScheduleEntry(startSeconds: 0, value: TargetRange(low: GlucoseValue(mgdL: 100), high: GlucoseValue(mgdL: 110)))],
                                        sensitivities: [ScheduleEntry(startSeconds: 0, value: GlucoseValue(mgdL: 70))],
                                        carbRatios: [ScheduleEntry(startSeconds: 0, value: 13)])
            return InsulinInputs(log: log, profiles: ProfileHistory([older1] + (recentProfile.map { [$0] } ?? [])),
                                 activity: activity, covered: HalfOpenDateInterval(start: start, end: generatedAt))
        }
        return ReportLoader(
            isSynthetic: true,
            revision: generatedAt,
            glucose: { interval in
                guard !empty else { return [] }
                return (Self.olderSamples(before: generatedAt) + recent).filter { interval.contains($0.measuredAt) }
            },
            treatments: { interval in
                guard !empty else { return .empty }
                let older = Self.olderTreatments(before: generatedAt)
                let all = TreatmentLog(boluses: older.boluses + recentTreatments.boluses,
                                       carbs: older.carbs + recentTreatments.carbs,
                                       tempBasals: older.tempBasals + recentTreatments.tempBasals,
                                       pumpEvents: recentTreatments.pumpEvents,
                                       overrides: older.overrides + recentTreatments.overrides,
                                       unquantifiedBoluses: older.unquantifiedBoluses,
                                       events: older.events)
                return TreatmentLog(boluses: all.boluses.filter { interval.contains($0.at) },
                                    carbs: all.carbs.filter { interval.contains($0.at) },
                                    tempBasals: all.tempBasals.filter { interval.contains($0.start) },
                                    pumpEvents: all.pumpEvents.filter { interval.contains($0.at) },
                                    overrides: all.overrides.filter { interval.contains($0.start) },
                                    unquantifiedBoluses: all.unquantifiedBoluses.filter { interval.contains($0.at) },
                                    events: all.events.filter { interval.contains($0.at) })
            },
            insulin: { _ in inputs() },
            shapes: { _ in
                empty ? TreatmentShapeSummary(treatments: [], profiles: []) : Self.demoShapes
            },
            forecasts: { interval in
                guard !empty else { return [] }
                let plain = SyntheticForecast.history(for: (Self.olderSamples(before: generatedAt) + recent).filter { interval.contains($0.measuredAt) })
                let weak = Self.weakSites(before: generatedAt)
                return plain.map { f in
                    // At a weak site glucose ends 35 mg/dL higher an hour later than the forecast says.
                    guard weak.contains(where: { $0.contains(f.issuedAt) }) else { return f }
                    return LoopForecast(id: f.id, issuedAt: f.issuedAt, startAt: f.startAt, interval: f.interval,
                                        valuesMgdL: f.valuesMgdL.enumerated().map { max(40, $0.element - 35 * Double($0.offset) / 12) })
                }
            },
            reportedIOB: { interval in
                empty ? [] : Self.demoIOB(inputs(), in: interval)
            },
            replay: Self.replaySource(recent: recent, generatedAt: generatedAt, empty: empty,
                                      profiles: Self.replayProfiles(recent: recentProfile, generatedAt: generatedAt))
        )
    }

    /// The demo profiles for replay: the earlier one from the start of the reports, the current one nine days ago,
    /// and a copy of it that starts 30 hours ago but was uploaded only 30 minutes ago, so the last day shows a
    /// profile that Loop may not have had yet (ADR 0017, RP11).
    nonisolated private static func replayProfiles(recent: TherapyProfile?, generatedAt: Date) -> [ReplayProfileVersion] {
        guard let recent else { return [] }
        let start = generatedAt.addingTimeInterval(-Double(reportDays + 2) * 86_400)
        let earlier = TherapyProfile(name: "Synthetic, earlier", startAt: start, timeZone: .current,
                                     basal: [ScheduleEntry(startSeconds: 0, value: 0.75), ScheduleEntry(startSeconds: 6 * 3600, value: 0.95)],
                                     targets: recent.targets)
        let backdated = TherapyProfile(name: "Synthetic, uploaded later", startAt: generatedAt.addingTimeInterval(-30 * 3600),
                                       timeZone: recent.timeZone, basal: recent.basal, targets: recent.targets,
                                       sensitivities: recent.sensitivities, carbRatios: recent.carbRatios)
        return [ReplayProfileVersion(profile: earlier, uploadedAt: start),
                ReplayProfileVersion(profile: recent, uploadedAt: recent.startAt),
                ReplayProfileVersion(profile: backdated, uploadedAt: generatedAt.addingTimeInterval(-30 * 60))]
    }

    /// Made-up Loop uploads, one per reading, with a duplicate upload, an upload without a cycle time, a stale
    /// repeat and a cycle without a forecast in the last few hours (ADR 0017). Generated on request; nothing is stored.
    nonisolated private static func replaySource(recent: [GlucoseSample], generatedAt: Date, empty: Bool,
                                                 profiles: [ReplayProfileVersion]) -> ReplaySource {
        guard !empty else { return ReplaySource(scope: "demo", uploads: { _ in ReplayUploads(telemetry: [], isTruncated: false) },
                                                forecast: { _ in nil }, coverage: { ReplayCoverage(deviceStatus: nil, treatments: nil) }) }
        var oddities: [String: SyntheticReplay.Oddity] = [:]
        let n = recent.count
        for (back, oddity) in [(12, SyntheticReplay.Oddity.duplicateUpload), (24, .failureWithoutCycleTime), (36, .staleRepeat), (48, .noForecast)]
        where n > back {
            oddities[recent[n - 1 - back].id] = oddity
        }
        let odd = oddities
        let all: @Sendable () -> [GlucoseSample] = { Self.olderSamples(before: generatedAt) + recent }
        let covered = HalfOpenDateInterval(start: generatedAt.addingTimeInterval(-Double(Self.reportDays) * 86_400), end: generatedAt)
        return ReplaySource(
            scope: "demo",
            uploads: { interval in
                let samples = all().filter { interval.contains($0.measuredAt) }
                let uploads = SyntheticReplay.uploads(for: samples, oddities: odd).filter { interval.contains($0.uploadedAt) }
                return ReplayUploads(telemetry: uploads, isTruncated: false)
            },
            forecast: { id in SyntheticReplay.forecast(id: id, samples: all(), oddities: odd) },
            coverage: { ReplayCoverage(deviceStatus: covered, treatments: covered) },
            profiles: { profiles },
            forecasts: { interval, maxValues in
                // One reading before the interval: a forecast needs the reading before its own.
                let every = all()
                let first = every.firstIndex { interval.contains($0.measuredAt) } ?? every.endIndex
                let samples = every[max(0, first - 1)...].prefix { $0.measuredAt < interval.end }
                let ids = Set(SyntheticReplay.uploads(for: Array(samples), oddities: odd).filter { interval.contains($0.uploadedAt) }.map(\.sourceID))
                return SyntheticReplay.forecasts(for: Array(samples), oddities: odd).filter { ids.contains($0.id) }.map {
                    LoopForecast(id: $0.id, issuedAt: $0.issuedAt, startAt: $0.startAt, interval: $0.interval,
                                 valuesMgdL: Array($0.valuesMgdL.prefix(maxValues)))
                }
            }
        )
    }

    /// A made-up Loop value 5 minutes before each meal, relative to the schedule as Loop reports it.
    nonisolated private static func demoIOB(_ inputs: InsulinInputs, in interval: HalfOpenDateInterval) -> [ReportedIOB] {
        let curve = InsulinActionCurve(.default)
        let wide = HalfOpenDateInterval(start: interval.start.addingTimeInterval(-curve.duration), end: interval.end)!
        let basal = BasalReconstruction(inputs: inputs, interval: wide)
        return inputs.log.carbs.sorted { $0.at < $1.at }.compactMap { c in
            let at = c.at.addingTimeInterval(-300)
            guard interval.contains(at) else { return nil }
            let onBoard = InsulinOnBoard(at: at, curve: curve, basal: basal, inputs: inputs)
            guard let bolus = onBoard.bolusUnits, let difference = onBoard.basalDifference else { return nil }
            return ReportedIOB(at: at, uploadedAt: at, units: bolus + difference)
        }
    }

    nonisolated static let reportDays = 90

    /// Two made-up sites at which insulin works less: one from the start, one after its first day.
    nonisolated private static func weakSites(before now: Date) -> [HalfOpenDateInterval] {
        func change(_ daysAgo: Int) -> Date { localDay(daysAgo, before: now).addingTimeInterval(16 * 3600) }
        return [HalfOpenDateInterval(start: change(21), end: change(18))!, HalfOpenDateInterval(start: change(35), end: change(33))!]
    }

    /// Synthetic readings for the 89 days before the last 24 h. A different seed from Live. Glucose rises
    /// after the meals of `olderTreatments`, and a few days have shapes for the data-quality checks.
    nonisolated static func olderSamples(before now: Date) -> [GlucoseSample] {
        let days = reportDays - 1
        let gaps = stride(from: 0, to: days, by: 10).map { d in (d * 288 + 100)..<(d * 288 + 124) }
        let plain = SyntheticCGMGenerator(seed: 7, clockOffset: Double(TimeZone.current.secondsFromGMT(for: now)), mealHours: [8, 12.5, 18.5])
            .generate(endingAt: now.addingTimeInterval(-24 * 3600), hours: days * 24, gaps: gaps)
        // Midnights are found once, not once per reading.
        let midnights = [3, 4, 6, 7, 8].reduce(into: [Int: Date]()) { $0[$1] = localDay($1, before: now) }
        /// Minutes after midnight of the day `daysAgo` days before today.
        func minute(_ date: Date, _ daysAgo: Int) -> Double {
            date.timeIntervalSince(midnights[daysAgo] ?? .distantPast) / 60
        }
        let varied = withKinds(plain, before: now)
        return varied.map { shaped($0, minute: minute) } + repeated(varied, minute: minute)
    }

    /// Made-up kinds of days for Atlas: two evenings a week with a late rise, and some of the nights after them
    /// with a slow low.
    nonisolated private static func withKinds(_ samples: [GlucoseSample], before now: Date) -> [GlucoseSample] {
        let today = localDay(0, before: now)
        return samples.map { s in
            let daysAgo = Int((today.timeIntervalSince(s.measuredAt) / 86_400).rounded(.up))
            let hour = 24 * Double(daysAgo) - today.timeIntervalSince(s.measuredAt) / 3600
            var value = s.glucose.mgdL
            if daysAgo % 7 == 2 || daysAgo % 7 == 3 {
                let d = (hour - 21.5) / 0.9
                value += 80 * exp(-0.5 * d * d)
            }
            if daysAgo > 10, daysAgo % 14 == 1 || daysAgo % 23 == 12, (1.5..<5).contains(hour) {
                // An hour down, an hour and a half low, an hour up.
                value += (60 - value) * min(1, min(hour - 1.5, 5 - hour))
            }
            guard value != s.glucose.mgdL else { return s }
            return GlucoseSample(id: s.id, measuredAt: s.measuredAt, glucose: GlucoseValue(mgdL: value.rounded()), trend: s.trend, source: s.source)
        }
    }

    /// Four made-up shapes: a fast drop and rebound at night, a slow low in the afternoon, one jump and
    /// 70 minutes without a change.
    nonisolated private static func shaped(_ s: GlucoseSample, minute: (Date, Int) -> Double) -> GlucoseSample {
        var value = s.glucose.mgdL
        let night = minute(s.measuredAt, 3)
        if (180..<240).contains(night) {
            // Down for 15 minutes, 30 minutes low, up for 15 minutes.
            let share = min(1, min(night - 180, 240 - night) / 15)
            value += (56 - value) * share
        }
        let afternoon = minute(s.measuredAt, 6)
        if (900..<1020).contains(afternoon) {
            let share = min(1, min(afternoon - 900, 1020 - afternoon) / 45)
            value += (62 - value) * share
        }
        let jump = minute(s.measuredAt, 7)
        if (600..<605).contains(jump) { value += 60 }
        let flat = minute(s.measuredAt, 8)
        if (120..<200).contains(flat) { value = 112 }
        guard value != s.glucose.mgdL else { return s }
        return GlucoseSample(id: s.id, measuredAt: s.measuredAt, glucose: GlucoseValue(mgdL: value.rounded()), trend: s.trend, source: s.source)
    }

    /// One reading uploaded twice and one with a second, different value.
    nonisolated private static func repeated(_ samples: [GlucoseSample], minute: (Date, Int) -> Double) -> [GlucoseSample] {
        samples.compactMap { s in
            let m = minute(s.measuredAt, 4)
            let isSame = (300..<305).contains(m)
            guard isSame || (400..<405).contains(m) else { return nil }
            let value = s.glucose.mgdL + (isSame ? 0 : 14)
            return GlucoseSample(id: s.id + "-again", measuredAt: s.measuredAt, glucose: GlucoseValue(mgdL: value), trend: s.trend, source: s.source)
        }
    }

    /// 3 h 10 min nine days ago without any upload, so one day shows a subtotal.
    nonisolated static func demoGap(before now: Date) -> HalfOpenDateInterval {
        let start = localDay(9, before: now).addingTimeInterval(2 * 3600)
        return HalfOpenDateInterval(start: start, end: start.addingTimeInterval(190 * 60))!
    }

    nonisolated private static func localDay(_ daysAgo: Int, before now: Date) -> Date {
        let calendar = ReportModel.calendar(.current)
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today.addingTimeInterval(-Double(daysAgo) * 86_400)
    }

    /// The field counts of a few made-up records.
    nonisolated static let demoShapes: TreatmentShapeSummary = {
        func record(_ i: Int, _ type: String, _ fields: [String: JSONValue]) -> NightscoutRecord {
            var o = fields
            o["identifier"] = .string("demo-\(i)")
            o["eventType"] = .string(type)
            o["created_at"] = .string("2026-01-01T00:00:00Z")
            o["syncIdentifier"] = .string("demo-sync-\(i)")
            return NightscoutRecord(collection: .treatments, json: .object(o))
        }
        let treatments = (0..<12).map { i in
            record(i, "Correction Bolus", ["insulin": .number(0.2), "programmed": .number(0.2), "automatic": .bool(i % 4 != 0), "insulinType": .string("Fiasp")])
        } + (12..<32).map { i in
            record(i, "Temp Basal", ["rate": .number(1), "absolute": .number(1), "duration": .number(30), "amount": .number(0.5)])
        } + [
            record(32, "Temp Basal", ["rate": .number(0), "duration": .number(35), "reason": .string("suspend")]),
            record(33, "Carb Correction", ["carbs": .number(45), "absorptionTime": .number(180), "userEnteredAt": .string("2026-01-01T00:00:00Z")]),
        ]
        let schedule = JSONValue.array([.object(["timeAsSeconds": .number(0), "value": .number(0.8)])])
        let profile = NightscoutRecord(collection: .profile, json: .object([
            "identifier": .string("demo-profile"), "startDate": .string("2026-01-01T00:00:00Z"), "defaultProfile": .string("Default"),
            "store": .object(["Default": .object(["timezone": .string("ETC/GMT+5"), "basal": schedule])]),
        ]))
        return TreatmentShapeSummary(treatments: treatments, profiles: [profile])
    }()

    /// Synthetic treatments for the older days, shaped like Loop's uploads: meals with a manual bolus
    /// a minute before, automatic boluses, temp basals with pauses that the schedule fills, one pump
    /// suspension, one gap and one bolus without an amount.
    nonisolated static func olderTreatments(before now: Date) -> TreatmentLog {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: now)
        var boluses: [BolusRecord] = []
        var carbs: [CarbRecord] = []
        var temps: [TempBasalRecord] = []
        // (minutes after midnight, grams, units)
        let meals: [(Double, Double, Double)] = [(480, 45, 4.0), (750, 35, 3.0), (1110, 60, 5.5)]
        for day in 1...reportDays {
            guard let start = calendar.date(byAdding: .day, value: -day, to: today) else { continue }
            for (i, meal) in meals.enumerated() {
                let at = start.addingTimeInterval(meal.0 * 60)
                carbs.append(CarbRecord(id: "demo-old-c\(day)-\(i)", at: at, grams: meal.1, absorptionMinutes: 180, enteredAt: at.addingTimeInterval(-70)))
                boluses.append(BolusRecord(id: "demo-old-b\(day)-\(i)", at: at.addingTimeInterval(-60), units: meal.2, kind: .manual))
            }
            for i in 0..<18 {
                let minutes = Double((i * 79 + day * 13) % 1380)
                let units = Double(2 + (i * 5 + day * 3) % 9) * 0.05
                boluses.append(BolusRecord(id: "demo-old-a\(day)-\(i)", at: start.addingTimeInterval(minutes * 60), units: units,
                                           kind: i == 7 && day % 6 == 0 ? .unknown : .automatic))
            }
            for slot in 0..<46 where slot % 5 != day % 5 {
                if day == 5, slot == 28 {
                    temps.append(TempBasalRecord(id: "demo-old-s", start: start.addingTimeInterval(14 * 3600), rate: 0, durationMinutes: 30, isSuspend: true))
                    continue
                }
                let wave = 0.9 + 0.7 * sin(Double(slot) / 5 + Double(day)) + 0.2 * sin(Double(slot) * 1.3)
                let rate = (max(0, wave) * 20).rounded() / 20
                temps.append(TempBasalRecord(id: "demo-old-t\(day)-\(slot)", start: start.addingTimeInterval(Double(slot) * 1800), rate: rate,
                                             durationMinutes: 30, amount: rate / 2))
            }
        }
        // More automatic insulin at the weak sites.
        for (i, site) in weakSites(before: now).enumerated() {
            for (k, hour) in stride(from: 1.0, to: site.duration / 3600, by: 2).enumerated() {
                boluses.append(BolusRecord(id: "demo-old-w\(i)-\(k)", at: site.start.addingTimeInterval(hour * 3600 + 420), units: 1.2, kind: .automatic))
            }
        }
        // A snack close to lunch, so two meals overlap.
        carbs.append(CarbRecord(id: "demo-old-snack", at: localDay(4, before: now).addingTimeInterval(14 * 3600), grams: 15, absorptionMinutes: 120))
        let overrides = [2, 11].map { day in
            OverrideRecord(id: "demo-old-o\(day)", start: localDay(day, before: now).addingTimeInterval(17 * 3600), durationMinutes: 150,
                           name: "Exercise", targetLow: GlucoseValue(mgdL: 140), targetHigh: GlucoseValue(mgdL: 150))
        }
        var events = [2, 11].map { LoggedEvent(id: "demo-old-x\($0)", at: localDay($0, before: now).addingTimeInterval(17 * 3600), kind: .exercise) }
        events += stride(from: 5, to: reportDays, by: 10).map {
            LoggedEvent(id: "demo-old-n\($0)", at: localDay($0, before: now).addingTimeInterval(9 * 3600), kind: .sensorChange)
        }
        events += stride(from: 3, to: reportDays, by: 3).map {
            LoggedEvent(id: "demo-old-p\($0)", at: localDay($0, before: now).addingTimeInterval(16 * 3600), kind: .siteChange)
        }
        // The last 24 h come from `treatments`, which Live shows.
        let limit = now.addingTimeInterval(-24 * 3600)
        let gap = demoGap(before: now)
        func keep(_ d: Date) -> Bool { d < limit && !gap.contains(d) }
        return TreatmentLog(boluses: boluses.filter { keep($0.at) }, carbs: carbs.filter { keep($0.at) },
                            tempBasals: temps.filter { keep($0.start) && $0.start < limit.addingTimeInterval(-3600) },
                            overrides: overrides.filter { keep($0.start) },
                            unquantifiedBoluses: [UnquantifiedBolus(id: "demo-old-u", at: localDay(12, before: now).addingTimeInterval(17 * 3600))],
                            events: events.filter { keep($0.at) })
    }

    /// A synthetic pod changed 30 h ago. Like Loop, it sends no reservoir number above 50 U.
    private var demoPod: PodStatusInputs {
        let changed = generatedAt.addingTimeInterval(-30 * 3600)
        return PodStatusInputs(
            pump: samples.last.map { PumpReport(at: $0.measuredAt, reservoirUnits: nil, manufacturer: "Insulet", message: nil) },
            lastReservoir: nil,
            siteChanges: [LoggedEvent(id: "demo-pod", at: changed, kind: .siteChange)],
            covered: HalfOpenDateInterval(start: changed, end: generatedAt))
    }

    /// Synthetic Loop and pump status for the demo, or nil when no device status was received.
    /// Values the demo does not have stay nil and show as unavailable, never as zero.
    var deviceStatus: DeviceStatusSummary? {
        switch scenario {
        case .noData:
            nil
        case .fresh, .stale, .offline, .high, .low:
            DeviceStatusSummary(
                iobUnits: -0.15,
                cobGrams: 12,
                loopCompletedAt: samples.last?.measuredAt,
                tempBasalUnitsPerHour: nil,
                pod: demoPod,
                reportedAt: samples.last?.measuredAt,
                isSynthetic: true
            )
        }
    }
}
