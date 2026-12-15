import Domain
import Foundation

/// Meals in three groups by the basal still active before the meal bolus (`analysis.mealbasal` v1,
/// ADR 0010). It shows whether lows were more common after more basal, next to what else differed.
/// It does not show a cause.
public struct MealBasalComparison: Sendable {
    public static let metricID = "analysis.mealbasal"
    public static let metricVersion = 1
    /// Lows can come after the default 3 hours, so these meals are always followed for 4.
    public static let observationHours = 4
    /// Each group needs this many meals. A reporting rule, not a statistical test.
    public static let minimumPerGroup = 5

    public enum Level: Int, CaseIterable, Sendable, Hashable { case lower, middle, higher }

    public struct Group: Sendable, Hashable {
        public let level: Level
        public let count: Int
        public let basalOnBoard: ClosedRange<Double>
        /// Meals with a value below 70 mg/dL in the time after them.
        public let lowCount: Int
        public let medianLowestMgdL: Double?
        public let medianStartMgdL: Double?
        public let medianGrams: Double?
        public let medianMealBolus: Double?
        /// Insulin left from boluses before the meal bolus.
        public let medianBolusOnBoard: Double?
    }

    /// Lower, middle, higher. Empty when there are too few meals.
    public let groups: [Group]
    /// Meals that could be used.
    public let usedCount: Int
    /// Meals in the range that have ended.
    public let finishedCount: Int
    public var requiredCount: Int { Self.minimumPerGroup * Level.allCases.count }

    /// `report` follows each meal for `observationHours`.
    public init(report: MealReport) {
        finishedCount = report.finished.count
        // A meal that began low would count as a low whatever the basal was.
        let used = report.comparable
            .filter { !$0.flags.contains(.startedLow) && $0.insulinBefore.onBoard.total != nil && $0.lowestMgdL != nil }
            .sorted { a, b in
                let x = a.insulinBefore.onBoard.basal ?? 0, y = b.insulinBefore.onBoard.basal ?? 0
                return x == y ? a.at < b.at : x < y
            }
        usedCount = used.count
        let parts = Level.allCases.count
        guard used.count >= Self.minimumPerGroup * parts else {
            groups = []
            return
        }
        groups = Level.allCases.map { level in
            let meals = used[(used.count * level.rawValue / parts)..<(used.count * (level.rawValue + 1) / parts)]
            let basal = meals.compactMap { $0.insulinBefore.onBoard.basal }
            func median(_ value: (MealEpisode) -> Double?) -> Double? { AGP.percentile(meals.compactMap(value).sorted(), 50) }
            return Group(
                level: level, count: meals.count, basalOnBoard: basal[0]...basal[basal.count - 1],
                lowCount: meals.filter { ($0.lowestMgdL ?? .infinity) < GlucoseEpisode.Kind.low.limitMgdL }.count,
                medianLowestMgdL: median { $0.lowestMgdL }, medianStartMgdL: median { $0.baselineMgdL },
                medianGrams: median { $0.grams }, medianMealBolus: median { $0.insulinBefore.mealBolusUnits },
                medianBolusOnBoard: median { $0.insulinBefore.onBoard.bolusUnits })
        }
    }
}
