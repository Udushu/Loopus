import DesignSystem
import Domain
import Foundation
import WidgetKit

/// What the app tells the Home Screen widget (ADR 0019). Holds no token: the widget reads that from the Keychain.
struct WidgetInputs: Equatable {
    var siteURL: URL?
    var unit: GlucoseUnit
    var range: UserRange
    var tightRange: UserRange
    var policy: FreshnessPolicy
    var palette: PaletteID
    var appearance: AppearanceSetting
    var chartColours: ChartColours
    /// The newest reading the app has. A new one asks the widget to reload.
    var latestReadingID: String?
}

/// Keeps the widget's settings in the shared Keychain group and asks WidgetKit for a reload when they
/// change or a newer reading arrives. Reloads asked while the app is in the foreground do not use the
/// widget's daily budget. Nothing here is a notification or an alarm.
@MainActor
enum WidgetBridge {
    private static var lastReadingID: String?
    private static var movedToken = false

    static func publish(_ inputs: WidgetInputs) {
        guard let siteURL = inputs.siteURL else {
            // Demo mode or disconnected: the widget forgets the site and asks to connect.
            if WidgetSettings.load() != nil {
                WidgetSettings.delete()
                WidgetCenter.shared.reloadAllTimelines()
            }
            lastReadingID = nil
            return
        }
        if !movedToken {
            KeychainTokenStore.shareWithWidget()
            movedToken = true
        }
        let settings = WidgetSettings(
            siteURL: siteURL,
            unit: inputs.unit,
            inRangeLowerMgdL: inputs.range.lower.mgdL,
            inRangeUpperMgdL: inputs.range.upper.mgdL,
            warningMinutes: inputs.policy.warningMinutes,
            staleMinutes: inputs.policy.staleMinutes,
            palette: inputs.palette,
            appearance: inputs.appearance,
            chartColours: inputs.chartColours,
            tightLowerMgdL: inputs.tightRange.lower.mgdL,
            tightUpperMgdL: inputs.tightRange.upper.mgdL
        )
        let changed = settings.save()
        if changed || inputs.latestReadingID != lastReadingID {
            WidgetCenter.shared.reloadAllTimelines()
        }
        lastReadingID = inputs.latestReadingID
    }
}
