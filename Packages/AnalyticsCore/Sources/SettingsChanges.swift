import Domain
import Foundation

/// A change of Loop's settings, found by comparing uploaded profiles (`analysis.changes` v1, ADR 0009).
/// All changes on one local day are one change. Descriptive: nothing says which settings are better.
public struct SettingsChange: Sendable, Hashable, Identifiable {
    public static let metricID = "analysis.changes"
    public static let metricVersion = 1

    public enum Field: CaseIterable, Sendable, Hashable {
        case basal, target, sensitivity, carbRatio, timeZone

        public var title: String {
            switch self {
            case .basal: "Scheduled basal"
            case .target: "Correction range"
            case .sensitivity: "Insulin sensitivity"
            case .carbRatio: "Carb ratio"
            case .timeZone: "Time zone"
            }
        }
    }

    /// The local day of the change. It belongs to neither side of a comparison.
    public let day: HalfOpenDateInterval
    public let at: Date
    public let before: TherapyProfile
    public let after: TherapyProfile
    public let fields: [Field]
    public var id: Date { day.start }

    /// Fields that differ. A field that one of the two uploads does not report is not a change.
    public static func differences(_ a: TherapyProfile, _ b: TherapyProfile) -> [Field] {
        func differ<V: Sendable & Hashable>(_ x: [ScheduleEntry<V>], _ y: [ScheduleEntry<V>]) -> Bool {
            !x.isEmpty && !y.isEmpty && merged(x) != merged(y)
        }
        return Field.allCases.filter { field in
            switch field {
            case .basal: return differ(a.basal, b.basal)
            case .target: return differ(a.targets, b.targets)
            case .sensitivity: return differ(a.sensitivities, b.sensitivities)
            case .carbRatio: return differ(a.carbRatios, b.carbRatios)
            case .timeZone:
                guard let x = a.timeZone, let y = b.timeZone, let at = b.startAt else { return false }
                return x.secondsFromGMT(for: at) != y.secondsFromGMT(for: at)
            }
        }
    }

    /// Entries that repeat the value before them change nothing.
    private static func merged<V: Sendable & Hashable>(_ schedule: [ScheduleEntry<V>]) -> [ScheduleEntry<V>] {
        var result: [ScheduleEntry<V>] = []
        for e in schedule where result.last?.value != e.value { result.append(e) }
        return result
    }

    /// Every change in the history, oldest first.
    public static func find(in history: ProfileHistory, calendar: Calendar) -> [SettingsChange] {
        struct Draft {
            let day: Date
            let at: Date
            let before: TherapyProfile
            var after: TherapyProfile
        }
        var drafts: [Draft] = []
        for (a, b) in zip(history.versions, history.versions.dropFirst()) {
            guard let at = b.startAt, !differences(a, b).isEmpty else { continue }
            let day = calendar.startOfDay(for: at)
            if drafts.last?.day == day {
                drafts[drafts.count - 1].after = b
            } else {
                drafts.append(Draft(day: day, at: at, before: a, after: b))
            }
        }
        return drafts.compactMap { c in
            let fields = differences(c.before, c.after)
            // No field left: changed and changed back on the same day.
            guard !fields.isEmpty, let next = calendar.date(byAdding: .day, value: 1, to: c.day),
                  let day = HalfOpenDateInterval(start: c.day, end: next) else { return nil }
            return SettingsChange(day: day, at: c.at, before: c.before, after: c.after, fields: fields)
        }
    }
}

/// The same number of whole local days before and after a change, with one set of settings on each side.
public struct ChangeWindows: Sendable, Hashable {
    /// Why there are fewer days than asked for.
    public enum Limit: Sendable, Hashable {
        case today, nextChange, previousChange, settingsUnknown, notDownloaded
    }

    public struct Search: Sendable, Hashable {
        /// Nil when there is not one whole day on each side.
        public let windows: ChangeWindows?
        public let limits: [Limit]
    }

    public static let choices = [7, 14]
    /// With fewer days a comparison is marked as short.
    public static let shortDays = 7

    public let days: Int
    public let before: HalfOpenDateInterval
    public let after: HalfOpenDateInterval

    /// `dataStart` is the oldest downloaded time, nil when nothing is downloaded.
    public static func find(for change: SettingsChange, in changes: [SettingsChange], history: ProfileHistory, requestedDays: Int,
                            dataStart: Date?, now: Date, calendar: Calendar) -> Search {
        func wholeDays(_ a: Date, _ b: Date) -> Int {
            b > a ? calendar.dateComponents([.day], from: a, to: b).day ?? 0 : 0
        }
        /// The first midnight at or after `date`.
        func nextMidnight(_ date: Date) -> Date {
            let start = calendar.startOfDay(for: date)
            return start == date ? start : calendar.date(byAdding: .day, value: 1, to: start) ?? date
        }

        struct Bound {
            let limit: Limit
            let days: Int
        }
        var bounds = [Bound(limit: .today, days: wholeDays(change.day.end, calendar.startOfDay(for: now)))]
        if let next = changes.first(where: { $0.day.start > change.day.start }) {
            bounds.append(Bound(limit: .nextChange, days: wholeDays(change.day.end, next.day.start)))
        }
        if let previous = changes.last(where: { $0.day.start < change.day.start }) {
            bounds.append(Bound(limit: .previousChange, days: wholeDays(previous.day.end, change.day.start)))
        } else if let first = history.versions.first?.startAt {
            bounds.append(Bound(limit: .settingsUnknown, days: wholeDays(nextMidnight(first), change.day.start)))
        }
        bounds.append(Bound(limit: .notDownloaded, days: dataStart.map { wholeDays(nextMidnight($0), change.day.start) } ?? 0))

        let days = min(requestedDays, bounds.map(\.days).min() ?? 0)
        let limits = days < requestedDays ? bounds.filter { $0.days == days }.map(\.limit) : []
        guard days > 0,
              let start = calendar.date(byAdding: .day, value: -days, to: change.day.start),
              let end = calendar.date(byAdding: .day, value: days, to: change.day.end),
              let before = HalfOpenDateInterval(start: start, end: change.day.start),
              let after = HalfOpenDateInterval(start: change.day.end, end: end) else {
            return Search(windows: nil, limits: limits)
        }
        return Search(windows: ChangeWindows(days: days, before: before, after: after), limits: limits)
    }
}

/// Glucose, insulin and context before and after one change of settings. No cause is claimed.
public struct SettingsComparison: Sendable {
    /// What else was going on. A difference here can explain a difference in glucose.
    public struct Context: Sendable, Hashable {
        public let days: Int
        public let weekendDays: Int
        public let overrideTime: TimeInterval
        public let suspendedTime: TimeInterval
        public let carbEntries: Int
        /// Nil when no carbs were logged.
        public let carbGramsPerDay: Double?
        public let events: [LoggedEvent.Kind: Int]
        public let treatmentsDownloaded: Bool
    }

    public let change: SettingsChange
    public let windows: ChangeWindows
    /// `current` is after the change, `previous` before it.
    public let glucose: GlucoseReportComparison
    public let insulinBefore: InsulinReport
    public let insulinAfter: InsulinReport
    public let contextBefore: Context
    public let contextAfter: Context

    public var isShort: Bool { windows.days < ChangeWindows.shortDays }
    public var isLowCoverage: Bool { glucose.current.isLowConfidence || glucose.previous.isLowConfidence }

    public init(change: SettingsChange, windows: ChangeWindows, samples: [GlucoseSample], inputs: InsulinInputs, calendar: Calendar,
                inRange: UserRange? = nil, tightRange: UserRange? = nil) {
        self.change = change
        self.windows = windows
        glucose = GlucoseReportComparison(
            current: GlucoseReport(timeline: GlucoseTimeline(samples: samples, interval: windows.after), inRange: inRange, tightRange: tightRange),
            previous: GlucoseReport(timeline: GlucoseTimeline(samples: samples, interval: windows.before), inRange: inRange, tightRange: tightRange))
        let before = InsulinReport(inputs: inputs, interval: windows.before, calendar: calendar)
        let after = InsulinReport(inputs: inputs, interval: windows.after, calendar: calendar)
        insulinBefore = before
        insulinAfter = after
        contextBefore = Self.context(windows.before, before, inputs, calendar)
        contextAfter = Self.context(windows.after, after, inputs, calendar)
    }

    private static func context(_ interval: HalfOpenDateInterval, _ insulin: InsulinReport, _ inputs: InsulinInputs, _ calendar: Calendar) -> Context {
        let days = ReportWindow.localDays(in: interval, calendar: calendar)
        let downloaded = inputs.covered.map { $0.start <= interval.start && $0.end >= interval.end } ?? false
        var events: [LoggedEvent.Kind: Int] = [:]
        for e in inputs.log.events.slice(in: interval, by: { $0.at }) { events[e.kind, default: 0] += 1 }
        let p = insulin.period
        return Context(days: days.count,
                       weekendDays: days.filter { calendar.isDateInWeekend($0.start) }.count,
                       overrideTime: inputs.log.overrideSpans(in: interval).reduce(0.0) { $0 + $1.duration },
                       suspendedTime: p.suspendedTime,
                       carbEntries: p.carbEntries,
                       carbGramsPerDay: p.carbEntries > 0 && !days.isEmpty ? p.carbGrams / Double(days.count) : nil,
                       events: events,
                       treatmentsDownloaded: downloaded)
    }
}
