import Foundation

/// What the Home Screen widget shows from Loop's newest upload (ADR 0019): insulin on board, the time of
/// the cycle and the forecast. As Loop reported it: nothing here is calculated, recommended or delivered.
/// Absent values are nil, never zero. Negative insulin on board is valid.
public struct LoopReport: Sendable, Hashable, Codable {
    /// The device status it came from.
    public let id: String
    /// Loop's cycle time, else the upload time.
    public let cycleAt: Date
    /// Units, as Loop reported them. Nil when not reported.
    public let iobUnits: Double?
    /// Loop's forecast, in mg/dL from `forecastStart`, `forecastInterval` apart. Empty when none was sent
    /// or it was rejected.
    public let forecastStart: Date?
    public let forecastInterval: TimeInterval
    public let forecastMgdL: [Double]

    public init(id: String, cycleAt: Date, iobUnits: Double?, forecastStart: Date?, forecastInterval: TimeInterval,
                forecastMgdL: [Double]) {
        self.id = id
        self.cycleAt = cycleAt
        self.iobUnits = iobUnits
        self.forecastStart = forecastStart
        self.forecastInterval = forecastInterval
        self.forecastMgdL = forecastMgdL
    }

    public var forecast: LoopForecast? {
        guard let forecastStart, forecastInterval > 0, !forecastMgdL.isEmpty else { return nil }
        return LoopForecast(id: id, issuedAt: cycleAt, startAt: forecastStart, interval: forecastInterval,
                            valuesMgdL: forecastMgdL)
    }
}
