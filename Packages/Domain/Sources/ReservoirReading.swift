import Foundation

/// A reservoir number and the time of the upload that had it.
public struct ReservoirReading: Sendable, Hashable {
    public let at: Date
    public let units: Double

    public init(at: Date, units: Double) {
        self.at = at
        self.units = units
    }
}
