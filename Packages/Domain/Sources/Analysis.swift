import Foundation

/// A recurring local time window chosen by the user, for example "School 09–14" on weekdays (spec §6.3).
/// Descriptive only. The defaults are examples, not clinical settings.
public struct TimeWindow: Sendable, Hashable, Codable, Identifiable {
    /// Weekday numbers as in `Calendar`: 1 is Sunday, 7 is Saturday.
    public static let everyDay: Set<Int> = [1, 2, 3, 4, 5, 6, 7]
    public static let schoolDays: Set<Int> = [2, 3, 4, 5, 6]
    public static let maximumNameLength = 24
    public static let maximumCount = 10

    public let id: UUID
    public let name: String
    /// Minutes after local midnight, 0..<1440.
    public let startMinute: Int
    /// Minutes after local midnight, 1...1440. At or before the start, the window ends the next day.
    public let endMinute: Int
    /// The days on which the window starts.
    public let weekdays: Set<Int>

    /// Nil when the name is empty, a time is out of range, the window is empty, or no day is chosen.
    public init?(id: UUID = UUID(), name: String, startMinute: Int, endMinute: Int, weekdays: Set<Int> = TimeWindow.everyDay) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (0..<1440).contains(startMinute), (1...1440).contains(endMinute),
              startMinute != endMinute, !weekdays.isEmpty, weekdays.isSubset(of: Self.everyDay) else { return nil }
        self.id = id
        self.name = String(trimmed.prefix(Self.maximumNameLength))
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
    }

    private enum CodingKeys: String, CodingKey { case id, name, startMinute, endMinute, weekdays }

    /// Stored windows go through the same checks as new ones.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let window = TimeWindow(id: try c.decode(UUID.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                                      startMinute: try c.decode(Int.self, forKey: .startMinute),
                                      endMinute: try c.decode(Int.self, forKey: .endMinute),
                                      weekdays: try c.decode(Set<Int>.self, forKey: .weekdays)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a usable time window"))
        }
        self = window
    }

    public var crossesMidnight: Bool { endMinute < startMinute }

    /// "00–06", or "07:30–09:00" when a limit is not on the hour.
    public var timeLabel: String {
        if startMinute % 60 == 0, endMinute % 60 == 0 {
            return String(format: "%02d–%02d", startMinute / 60, endMinute / 60)
        }
        return String(format: "%02d:%02d–%02d:%02d", startMinute / 60, startMinute % 60, endMinute / 60, endMinute % 60)
    }

    public static let defaults: [TimeWindow] = [
        TimeWindow(id: fixedID(1), name: "Overnight", startMinute: 0, endMinute: 360)!,
        TimeWindow(id: fixedID(2), name: "Breakfast", startMinute: 360, endMinute: 540)!,
        TimeWindow(id: fixedID(3), name: "School", startMinute: 540, endMinute: 840, weekdays: schoolDays)!,
        TimeWindow(id: fixedID(4), name: "Afternoon", startMinute: 840, endMinute: 1080)!,
        TimeWindow(id: fixedID(5), name: "Evening", startMinute: 1080, endMinute: 1440)!,
    ]

    private static func fixedID(_ n: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, n))
    }
}

/// One forecast uploaded by Loop: values in mg/dL from `startAt`, `interval` seconds apart.
/// Never a measurement and never a dose.
public struct LoopForecast: Sendable, Hashable, Identifiable {
    public let id: String
    /// The Loop cycle time, or the upload time when Loop gave none.
    public let issuedAt: Date
    public let startAt: Date
    public let interval: TimeInterval
    public let valuesMgdL: [Double]

    public init(id: String, issuedAt: Date, startAt: Date, interval: TimeInterval, valuesMgdL: [Double]) {
        self.id = id
        self.issuedAt = issuedAt
        self.startAt = startAt
        self.interval = interval
        self.valuesMgdL = valuesMgdL
    }

    /// The forecast at `date`, on a straight line between its two nearest points. Nil outside its points.
    public func value(at date: Date) -> Double? {
        guard interval > 0, !valuesMgdL.isEmpty else { return nil }
        let x = date.timeIntervalSince(startAt) / interval
        guard x >= 0, x <= Double(valuesMgdL.count - 1) else { return nil }
        let i = Int(x.rounded(.down))
        let j = min(i + 1, valuesMgdL.count - 1)
        return valuesMgdL[i] + (valuesMgdL[j] - valuesMgdL[i]) * (x - Double(i))
    }
}

/// Something logged that can explain a pattern. Only the kind and the time: the text of a note is never kept.
public struct LoggedEvent: Sendable, Hashable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable, Hashable {
        case sensorChange, siteChange, exercise, note

        public var title: String {
            switch self {
            case .sensorChange: "Sensor change"
            case .siteChange: "Pod or site change"
            case .exercise: "Exercise"
            case .note: "Note"
            }
        }
    }

    public let id: String
    public let at: Date
    public let kind: Kind

    public init(id: String, at: Date, kind: Kind) {
        self.id = id
        self.at = at
        self.kind = kind
    }
}
