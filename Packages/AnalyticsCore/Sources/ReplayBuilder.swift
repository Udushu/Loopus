import Domain
import Foundation

/// Builds the anchors of cycle replay from device-status uploads (`replay.grouping` v1, ADR 0017).
///
/// Pure and deterministic: the same uploads in any order give the same window. Uploads are grouped only when
/// they share a device and an exact cycle time; nothing is merged across uploads, and a cycle is never invented
/// where Loop reported none.
public enum ReplayBuilder {
    public static let policyID = "replay.grouping"
    public static let policyVersion = 1

    /// Uploads are read this much before and after the interval, by upload time. A cycle uploaded late, and a
    /// repeat of a cycle from before the interval, are then still grouped with the uploads they belong to.
    public static let uploadMargin: TimeInterval = 6 * 3600
    /// An upload more than this before its own cycle time is flagged: a clock may be off.
    public static let clockSkewTolerance: TimeInterval = 60
    /// The reading at an anchor is looked for this far back, no further.
    public static let anchorReadingLookback: TimeInterval = 60 * 60

    /// The local calendar day that holds `date`, as `[start of day, start of next day)`. 23 or 25 hours long
    /// on a daylight-saving change.
    public static func day(containing date: Date, calendar: Calendar) -> HalfOpenDateInterval {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return HalfOpenDateInterval(start: start, end: end) ?? HalfOpenDateInterval(start: start, end: start.addingTimeInterval(86_400))!
    }

    /// The upload times to read from the cache for the anchors of `interval`.
    public static func uploadInterval(for interval: HalfOpenDateInterval) -> HalfOpenDateInterval {
        HalfOpenDateInterval(start: interval.start.addingTimeInterval(-uploadMargin), end: interval.end.addingTimeInterval(uploadMargin))!
    }

    /// The anchors whose time is in `interval`.
    /// - Parameter uploads: uploads of one site, read for `uploadInterval(for: interval)`, in any order.
    public static func window(uploads: [ReplayTelemetry], in interval: HalfOpenDateInterval) -> ReplayWindow {
        let sorted = uploads.sorted(by: uploadOrder)
        var groups: [GroupKey: [ReplayTelemetry]] = [:]
        var uploadOnly: [ReplayTelemetry] = []
        var deviceOnly: [ReplayTelemetry] = []
        for upload in sorted {
            guard upload.hasLoop else { deviceOnly.append(upload); continue }
            guard let loopAt = upload.loopAt else { uploadOnly.append(upload); continue }
            let key = discriminator(upload).map { GroupKey.device($0, loopAt) } ?? .unknownSource(upload.sourceID)
            groups[key, default: []].append(upload)
        }

        var groupsPerCycleTime: [Date: Int] = [:]
        for members in groups.values { groupsPerCycleTime[members[0].loopAt!, default: 0] += 1 }

        var cycles: [ReplayCycle] = []
        for members in groups.values {
            // Members are in upload order, so the first is the earliest retained upload.
            let original = members[0]
            let loopAt = original.loopAt!
            var alternates: [ReplayTelemetry] = []
            for later in members.dropFirst() {
                if let failure = later.failureReason, failure != original.failureReason {
                    // A new failure under an old cycle time: an event at its upload time, not a new cycle.
                    cycles.append(ReplayCycle(anchor: anchor(later, at: later.uploadedAt, .uploadOnly), original: later,
                                              flags: [.repeatsEarlierCycleTime], repeatedCycleAt: loopAt))
                } else {
                    alternates.append(later)
                }
            }
            var flags: Set<ReplayFlag> = []
            if discriminator(original) == nil { flags.insert(.sourceNotReported) }
            if groupsPerCycleTime[loopAt, default: 0] > 1 { flags.insert(.timestampSharedWithOtherSource) }
            if original.uploadedAt < loopAt.addingTimeInterval(-clockSkewTolerance) { flags.insert(.uploadedBeforeCycleTime) }
            cycles.append(ReplayCycle(anchor: anchor(original, at: loopAt, .reportedCycle), original: original,
                                      alternates: alternates, flags: flags))
        }
        for upload in uploadOnly {
            cycles.append(ReplayCycle(anchor: anchor(upload, at: upload.uploadedAt, .uploadOnly), original: upload))
        }

        return ReplayWindow(
            interval: interval,
            cycles: cycles.filter { interval.contains($0.anchor.anchorAt) }.sorted(by: cycleOrder),
            deviceOnly: deviceOnly.filter { interval.contains($0.uploadedAt) }
        )
    }

    /// The latest reading measured at or before `anchor`, at most `anchorReadingLookback` earlier. A reading after
    /// the anchor is never used, and nothing is interpolated.
    /// - Parameter samples: readings sorted by measured time, oldest first.
    public static func anchorReading(at anchor: Date, in samples: [GlucoseSample],
                                     freshness policy: FreshnessPolicy = .default) -> ReplayAnchorReading? {
        // First index measured after the anchor.
        var low = 0, high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].measuredAt <= anchor { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let sample = samples[low - 1]
        let age = anchor.timeIntervalSince(sample.measuredAt)
        guard age <= anchorReadingLookback else { return nil }
        return ReplayAnchorReading(sample: sample, age: age,
                                   freshness: policy.classify(sourceTimestamp: sample.measuredAt, now: anchor))
    }

    /// Loop's usual time between cycles. Used only to decide when a chosen time is in a gap.
    public static let nominalCyclePeriod: TimeInterval = 5 * 60

    /// What a tap or a drag at a time chooses.
    public enum Pick: Sendable, Hashable {
        /// The anchor at this index, `offset` seconds from the chosen time (anchor minus chosen).
        case cycle(index: Int, offset: TimeInterval)
        /// No anchor within half a cycle period: the nearest ones before and after, if any.
        /// A gap is never shown as a cycle.
        case gap(previous: Int?, next: Int?)
    }

    /// The anchor nearest to `date` among `cycles` (sorted by anchor time), or a gap when the nearest is more
    /// than half a nominal cycle period away. Of two equally near, the earlier.
    public static func pick(near date: Date, in cycles: [ReplayCycle]) -> Pick {
        let i = SortedSearch.firstIndex(count: cycles.count) { cycles[$0].anchor.anchorAt >= date }
        let previous = i > 0 ? i - 1 : nil
        let next = i < cycles.count ? i : nil
        func distance(_ k: Int?) -> TimeInterval { k.map { abs(cycles[$0].anchor.anchorAt.timeIntervalSince(date)) } ?? .infinity }
        let best = distance(previous) <= distance(next) ? previous : next
        guard let best, distance(best) <= nominalCyclePeriod / 2 else { return .gap(previous: previous, next: next) }
        return .cycle(index: best, offset: cycles[best].anchor.anchorAt.timeIntervalSince(date))
    }

    /// A failure reason is shown at most this long.
    public static let failureReasonLength = 120

    /// A failure reason as reported, for display: one line, at most `failureReasonLength` characters. Nil when it
    /// may hold an address, a token or an e-mail address; the screen then says only that a failure was reported.
    public static func displayableFailure(_ reason: String?) -> String? {
        guard let reason else { return nil }
        let oneLine = reason.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !oneLine.isEmpty else { return nil }
        let lower = oneLine.lowercased()
        if ["://", "www.", "token", "secret", "api_key", "apikey", "password", "@"].contains(where: { lower.contains($0) }) { return nil }
        return oneLine.count > failureReasonLength ? String(oneLine.prefix(failureReasonLength - 1)) + "…" : oneLine
    }

    /// Why a stored forecast is not shown.
    public enum ForecastIssue: Error, Sendable, Hashable {
        case noValues
        case valueNotFinite(index: Int)
        case invalidInterval
    }

    /// Checks a stored forecast before it is drawn or compared. A forecast with a bad element is rejected whole:
    /// closing the hole would move every later value to the wrong time.
    public static func forecast(sourceID: String, startAt: Date, interval: TimeInterval, valuesMgdL: [Double],
                                intervalIsAssumed: Bool) -> Result<ReplayForecast, ForecastIssue> {
        guard !valuesMgdL.isEmpty else { return .failure(.noValues) }
        guard interval.isFinite, interval > 0 else { return .failure(.invalidInterval) }
        if let index = valuesMgdL.firstIndex(where: { !$0.isFinite }) { return .failure(.valueNotFinite(index: index)) }
        return .success(ReplayForecast(sourceID: sourceID, startAt: startAt, interval: interval,
                                       valuesMgdL: valuesMgdL, intervalIsAssumed: intervalIsAssumed))
    }

    // MARK: Ordering and grouping

    private enum GroupKey: Hashable {
        case device(String, Date)
        /// Without a device, an upload is its own group.
        case unknownSource(String)
    }

    private static func discriminator(_ upload: ReplayTelemetry) -> String? {
        guard let device = upload.device, !device.isEmpty else { return nil }
        return device
    }

    private static func anchor(_ upload: ReplayTelemetry, at date: Date, _ kind: ReplayAnchorKind) -> ReplayAnchor {
        ReplayAnchor(sourceID: upload.sourceID, anchorAt: date, uploadedAt: upload.uploadedAt, kind: kind,
                     sourceDiscriminator: discriminator(upload))
    }

    private static func uploadOrder(_ a: ReplayTelemetry, _ b: ReplayTelemetry) -> Bool {
        a.uploadedAt != b.uploadedAt ? a.uploadedAt < b.uploadedAt : a.sourceID < b.sourceID
    }

    private static func cycleOrder(_ a: ReplayCycle, _ b: ReplayCycle) -> Bool {
        if a.anchor.anchorAt != b.anchor.anchorAt { return a.anchor.anchorAt < b.anchor.anchorAt }
        if a.anchor.kind != b.anchor.kind { return a.anchor.kind == .reportedCycle }
        return a.anchor.sourceID < b.anchor.sourceID
    }
}
