import DesignSystem
import Domain
import Foundation

/// What the Home Screen widget needs from the app's settings (ADR 0018). Written by the app, read by the widget.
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

    var range: UserRange {
        UserRange(lower: GlucoseValue(mgdL: inRangeLowerMgdL), upper: GlucoseValue(mgdL: inRangeUpperMgdL)) ?? .defaultInRange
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
