import AnalyticsCore
import Domain
import SwiftUI

/// The boluses and carbs around one meal in time order (ADR 0011). One row per entry: carbs and a bolus
/// share a row only when they were entered together.
struct MealEntryList: View {
    let meal: MealEpisode
    let timeZone: TimeZone
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func time(_ entry: MealEntry) -> String {
        let m = Int((entry.at.timeIntervalSince(meal.at) / 60).rounded())
        let offset = m == 0 ? "at the meal" : m < 0 ? "\(-m) min before" : "\(m) min after"
        return "\(AnalysisFormat.time(entry.at, timeZone)), \(offset)"
    }

    private func amount(_ entry: MealEntry) -> String {
        if entry.isBolusAmountUnknown { return "amount unknown" }
        return [entry.bolus.map { "\(LiveFormat.units($0.units)) U" }, entry.carbs.map { "\(LiveFormat.grams($0.grams)) g" }]
            .compactMap { $0 }.joined(separator: " + ")
    }

    private func detail(_ entry: MealEntry) -> String {
        var parts: [String] = []
        switch (entry.bolus, entry.carbs) {
        case let (bolus?, carbs?):
            parts.append("Bolus and carbs entered together")
            if abs(carbs.at.timeIntervalSince(bolus.at)) >= 60 { parts.append("carbs set for \(AnalysisFormat.time(carbs.at, timeZone))") }
        case (_?, nil): parts.append("Bolus")
        case (nil, _?): parts.append("Carbs")
        case (nil, nil): parts.append("Bolus")
        }
        if entry.bolus?.kind == .unknown { parts.append("bolus type not reported") }
        if entry.isOtherMeal { parts.append("counts as another meal") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        let automatic = meal.insulin.bolus(.automatic)
        SectionTitle(title: "Boluses and carbs", caption: "reported by Loop")
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            ForEach(meal.entries) { entry in
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(time(entry))
                        Text(detail(entry)).font(.footnote).foregroundStyle(theme.ink2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(amount(entry)).fontWeight(.semibold)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("mealEntry")
                Hairline()
            }
            LabeledContent(automatic.count > 0 ? "Automatic boluses, \(automatic.count)" : "Automatic boluses",
                           value: automatic.count > 0 ? "\(LiveFormat.units(automatic.units)) U" : "none")
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("mealAutomaticRow")
            Hairline()
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(theme.ink)
        Footnote("From 30 minutes before the meal to the end of the time shown. \"Together\" means that the bolus started within 2 minutes of saving the carbs. Descriptive only: this does not say whether a dose or its timing was right.")
    }
}
