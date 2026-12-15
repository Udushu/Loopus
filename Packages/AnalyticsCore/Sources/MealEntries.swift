import Domain
import Foundation

/// Which carb entry was made together with which bolus (`analysis.mealentries` v1, ADR 0011).
/// Loop uploads no link. It does upload when the carbs were entered, and it saves the carbs just before
/// it sends the bolus, so the two times are close. Without the entry time nothing is linked.
struct BolusCarbLinks {
    /// The longest time from saving the carbs to the start of the bolus.
    static let longestDelay: TimeInterval = 2 * 60
    /// Uploaded times can be rounded to the second.
    static let rounding: TimeInterval = 5

    private(set) var carbsByBolus: [String: CarbRecord] = [:]
    private(set) var bolusByCarbs: [String: BolusRecord] = [:]

    /// One bolus for one carb entry, the closest pair first. Automatic boluses are never linked.
    init(_ log: TreatmentLog) {
        struct Pair {
            let delay: TimeInterval
            let bolus: BolusRecord
            let carbs: CarbRecord
        }
        var pairs: [Pair] = []
        for c in log.carbs {
            // One record with insulin and carbs ("Meal Bolus") gives both with the same ID and time.
            let same = HalfOpenDateInterval(start: c.at, end: c.at.addingTimeInterval(0.001))!
            for b in log.boluses.slice(in: same, by: { $0.at }) where b.id == c.id {
                pairs.append(Pair(delay: -1, bolus: b, carbs: c))
            }
            guard let entered = c.enteredAt else { continue }
            let near = HalfOpenDateInterval(start: entered.addingTimeInterval(-Self.rounding),
                                            end: entered.addingTimeInterval(Self.longestDelay + 0.001))!
            for b in log.boluses.slice(in: near, by: { $0.at }) where b.kind != .automatic && b.id != c.id {
                pairs.append(Pair(delay: abs(b.at.timeIntervalSince(entered)), bolus: b, carbs: c))
            }
        }
        pairs.sort { ($0.delay, $0.bolus.id, $0.carbs.id) < ($1.delay, $1.bolus.id, $1.carbs.id) }
        for p in pairs where carbsByBolus[p.bolus.id] == nil && bolusByCarbs[p.carbs.id] == nil {
            carbsByBolus[p.bolus.id] = p.carbs
            bolusByCarbs[p.carbs.id] = p.bolus
        }
    }
}

/// One thing the user entered around a meal: a bolus, carbs, or both together. Automatic boluses are not entries.
public struct MealEntry: Sendable, Hashable, Identifiable {
    public static let metricID = "analysis.mealentries"
    public static let metricVersion = 1

    public let id: String
    /// The time of the bolus, else of the carbs.
    public let at: Date
    public let bolus: BolusRecord?
    public let carbs: CarbRecord?
    /// A bolus without an amount. It is unknown, not zero.
    public let isBolusAmountUnknown: Bool
    /// The carbs count as another meal.
    public let isOtherMeal: Bool

    /// Everything in `interval`, oldest first. A bolus or carb entry outside it is included when it was
    /// made together with one inside. `mealCarbs` holds the IDs of the carb entries that form the meal.
    static func list(_ log: TreatmentLog, links: BolusCarbLinks, in interval: HalfOpenDateInterval, mealCarbs: Set<String>) -> [MealEntry] {
        func entry(_ bolus: BolusRecord?, _ carbs: CarbRecord?) -> MealEntry? {
            guard let at = bolus?.at ?? carbs?.at else { return nil }
            return MealEntry(id: "\(bolus?.id ?? "")+\(carbs?.id ?? "")", at: at, bolus: bolus, carbs: carbs, isBolusAmountUnknown: false,
                             isOtherMeal: carbs.map { !mealCarbs.contains($0.id) } ?? false)
        }
        var result: [MealEntry] = []
        for b in log.boluses.slice(in: interval, by: { $0.at }) where b.kind != .automatic {
            if let e = entry(b, links.carbsByBolus[b.id]) { result.append(e) }
        }
        for c in log.carbs.slice(in: interval, by: { $0.at }) {
            let bolus = links.bolusByCarbs[c.id]
            // Already listed with its bolus.
            if let bolus, bolus.kind != .automatic, interval.contains(bolus.at) { continue }
            if let e = entry(bolus, c) { result.append(e) }
        }
        for u in log.unquantifiedBoluses.slice(in: interval, by: { $0.at }) {
            result.append(MealEntry(id: "unknown+\(u.id)", at: u.at, bolus: nil, carbs: nil, isBolusAmountUnknown: true, isOtherMeal: false))
        }
        return result.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }
}
