import Domain
import Foundation

/// The Home Screen widget's second request (ADR 0019): Loop's newest device statuses, for insulin on board,
/// the forecast and the time of the last cycle. Read-only, through the same client, allowlist and token
/// exchange as the app. Nothing is sent to Loop.
public enum LatestLoop {
    /// A few records, because a failed cycle or another uploader can be the newest one.
    public static let pageLimit = 10
    /// Loop uploads 5-minute forecasts (docs/nightscout-api-mapping.md §7).
    public static let forecastInterval: TimeInterval = 5 * 60

    /// The query for `[now - window, now + futureTolerance)`, newest first.
    public static func query(window: TimeInterval, now: Date) -> SearchQuery {
        let field = NightscoutCollection.devicestatus.dateField
        return SearchQuery(limit: pageLimit, sort: .descending(field), filters: [
            .date(field, .gte, now.addingTimeInterval(-window)),
            .date(field, .lt, now.addingTimeInterval(RecentGlucose.futureTolerance)),
        ])
    }

    public static func fetch(from source: any NightscoutReading, window: TimeInterval, now: Date) async throws -> LoopReport? {
        let records = try await source.search(.devicestatus, query(window: window, now: now))
        return decode(records)
    }

    /// The newest record with Loop's insulin on board or forecast. A failed cycle, which reports neither, is
    /// skipped, so its age grows until Loop completes a cycle again. Nil when no record has either.
    public static func decode(_ records: [NightscoutRecord]) -> LoopReport? {
        records
            .compactMap { record -> (DeviceStatusDTO, DeviceStatusDTO.LoopStatus)? in
                guard case .success(let dto) = DeviceStatusDTO.decode(record), let loop = dto.loop,
                      loop.iob != nil || !loop.predictedValues.isEmpty else { return nil }
                return (dto, loop)
            }
            .max { ($0.1.timestamp ?? $0.0.createdAt, $0.0.sourceID) < ($1.1.timestamp ?? $1.0.createdAt, $1.0.sourceID) }
            .map { pair in
                let (dto, loop) = pair
                return LoopReport(id: dto.sourceID, cycleAt: loop.timestamp ?? dto.createdAt, iobUnits: loop.iob,
                           forecastStart: loop.predictedValues.isEmpty ? nil : loop.predictedStart,
                           forecastInterval: forecastInterval, forecastMgdL: loop.predictedValues)
            }
    }
}
