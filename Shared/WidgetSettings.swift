import DesignSystem
import Domain
import Foundation

/// What the Home Screen widget needs from the app's settings (ADR 0019). Written by the app, read by the widget.
/// Kept in the shared Keychain group with the token, because without an App Group the widget cannot read
/// the app's UserDefaults. Holds no token. Absent means no site is connected.
struct WidgetSettings: Codable, Equatable, Sendable {
    static let account = "widgetSettings"

    /// The Nightscout site address (not a secret, but never logged).
    var siteURL: URL
    var unit: GlucoseUnit
    var inRangeLowerMgdL: Double
    var inRangeUpperMgdL: Double
    var warningMinutes: Int
    var staleMinutes: Int
    var palette: PaletteID
    /// The app's Light, Dark or System setting: the widget follows the app, not only the phone (owner, 2026-12-26).
    var appearance: AppearanceSetting
    /// Colour or monochrome chart lines, as in the app (ADR 0020).
    var chartColours: ChartColours
    var tightLowerMgdL: Double
    var tightUpperMgdL: Double

    var range: UserRange {
        UserRange(lower: GlucoseValue(mgdL: inRangeLowerMgdL), upper: GlucoseValue(mgdL: inRangeUpperMgdL)) ?? .defaultInRange
    }

    var tightRange: UserRange {
        UserRange(lower: GlucoseValue(mgdL: tightLowerMgdL), upper: GlucoseValue(mgdL: tightUpperMgdL)) ?? .defaultTightRange
    }

    var freshnessPolicy: FreshnessPolicy {
        FreshnessPolicy(warningMinutes: warningMinutes, staleMinutes: staleMinutes) ?? .default
    }

    static func load() -> WidgetSettings? {
        guard let data = try? SharedKeychain.read(account) else { return nil }
        return try? JSONDecoder().decode(WidgetSettings.self, from: data)
    }

    /// Saves only when something changed, and says whether it did.
    @discardableResult
    func save() -> Bool {
        guard Self.load() != self, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? SharedKeychain.save(data, account: Self.account)) != nil
    }

    static func delete() {
        SharedKeychain.delete(account)
    }
}

extension WidgetSettings {
    private enum CodingKeys: String, CodingKey {
        case siteURL, unit, inRangeLowerMgdL, inRangeUpperMgdL, warningMinutes, staleMinutes, palette
        case appearance, chartColours, tightLowerMgdL, tightUpperMgdL
    }

    /// Settings saved by an earlier version have no appearance, chart colours or tight range: the defaults apply
    /// until the app saves them again.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        siteURL = try c.decode(URL.self, forKey: .siteURL)
        unit = try c.decode(GlucoseUnit.self, forKey: .unit)
        inRangeLowerMgdL = try c.decode(Double.self, forKey: .inRangeLowerMgdL)
        inRangeUpperMgdL = try c.decode(Double.self, forKey: .inRangeUpperMgdL)
        warningMinutes = try c.decode(Int.self, forKey: .warningMinutes)
        staleMinutes = try c.decode(Int.self, forKey: .staleMinutes)
        palette = try c.decode(PaletteID.self, forKey: .palette)
        appearance = try c.decodeIfPresent(AppearanceSetting.self, forKey: .appearance) ?? .system
        chartColours = try c.decodeIfPresent(ChartColours.self, forKey: .chartColours) ?? .colour
        tightLowerMgdL = try c.decodeIfPresent(Double.self, forKey: .tightLowerMgdL) ?? UserRange.defaultTightRange.lower.mgdL
        tightUpperMgdL = try c.decodeIfPresent(Double.self, forKey: .tightUpperMgdL) ?? UserRange.defaultTightRange.upper.mgdL
    }
}
