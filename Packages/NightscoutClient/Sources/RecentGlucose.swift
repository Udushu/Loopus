import Domain
import Foundation

/// The first request of the Home Screen widget (ADR 0019): the glucose of the last few hours, newest first,
/// in one page. Read-only, through the same client, allowlist and token exchange as the app.
public enum RecentGlucose {
    /// 3 hours of 5-minute readings is 36; the limit leaves room for 1-minute sensors.
    public static let pageLimit = 200
    /// A reading dated slightly ahead of the phone's clock is still the newest one.
    public static let futureTolerance: TimeInterval = 5 * 60

    /// The query for `[now - window, now + futureTolerance)`, newest first.
    public static func query(window: TimeInterval, now: Date) -> SearchQuery {
        let field = NightscoutCollection.entries.dateField
        return SearchQuery(limit: pageLimit, sort: .descending(field), filters: [
            .date(field, .gte, now.addingTimeInterval(-window)),
            .date(field, .lt, now.addingTimeInterval(futureTolerance)),
        ])
    }

    /// Fetches and decodes. Records that are not glucose, or not valid, are left out, never shown as zero.
    /// Returns the readings oldest first, one per source ID.
    public static func fetch(from source: any NightscoutReading, window: TimeInterval, now: Date) async throws -> [GlucoseSample] {
        let records = try await source.search(.entries, query(window: window, now: now))
        return decode(records)
    }

    public static func decode(_ records: [NightscoutRecord]) -> [GlucoseSample] {
        var seen = Set<String>()
        return records
            .compactMap { record -> GlucoseSample? in
                if case .success(let dto) = EntryDTO.decode(record) { return dto.sample }
                return nil
            }
            .sorted { $0.measuredAt < $1.measuredAt }
            .filter { seen.insert($0.id).inserted }
    }
}
