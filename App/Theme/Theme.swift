import DesignSystem
import SwiftUI
import UIKit

/// Maps `DesignSystem` tokens to SwiftUI colours. This is the only place that turns tokens into `Color`.
/// Each colour is dynamic: it resolves to the light or dark token from the current trait collection.
struct Theme: Equatable {
    let palette: PaletteID

    let ground: Color
    let plate: Color
    let ink: Color
    let ink2: Color
    let hair: Color
    let accent: Color
    let accentSoft: Color
    let range: Color
    let tight: Color

    // Glucose meaning. The same in every palette (DESIGN.md, The Fixed Meaning Rule).
    let low: Color
    let lowWash: Color
    let high: Color
    let highWash: Color

    init(palette: PaletteID) {
        self.palette = palette
        let t = palette.tokens
        func dynamic(_ path: KeyPath<TokenSet, RGB>) -> Color {
            Theme.dynamic(light: t.light[keyPath: path], dark: t.dark[keyPath: path])
        }
        ground = dynamic(\.ground)
        plate = dynamic(\.plate)
        ink = dynamic(\.ink)
        ink2 = dynamic(\.ink2)
        hair = dynamic(\.hair)
        accent = dynamic(\.accent)
        accentSoft = dynamic(\.accentSoft)
        range = dynamic(\.range)
        tight = dynamic(\.tight)
        low = Theme.dynamic(GlucoseMeaningTokens.low)
        lowWash = Theme.dynamic(GlucoseMeaningTokens.lowWash)
        high = Theme.dynamic(GlucoseMeaningTokens.high)
        highWash = Theme.dynamic(GlucoseMeaningTokens.highWash)
    }

    static func == (lhs: Theme, rhs: Theme) -> Bool { lhs.palette == rhs.palette }

    /// A fixed colour that ignores the appearance. Used where both modes are drawn side by side.
    static func fixed(_ rgb: RGB) -> Color {
        Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }

    private static func dynamic(_ c: ModeColor) -> Color {
        dynamic(light: c.light, dark: c.dark)
    }

    private static func dynamic(light: RGB, dark: RGB) -> Color {
        let l = UIColor(red: light.r, green: light.g, blue: light.b, alpha: 1)
        let d = UIColor(red: dark.r, green: dark.g, blue: dark.b, alpha: 1)
        return Color(UIColor { traits in traits.userInterfaceStyle == .dark ? d : l })
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme(palette: .default)
}

/// Light, dark or follow the system. A display preference, stored in UserDefaults.
enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// UserDefaults keys for display preferences. Nothing secret is stored here.
enum SettingsKey {
    static let appearance = "appearance"
    static let palette = "palette"
    static let demoChosen = "demoChosen"
    static let inRangeLower = "inRangeLowerMgdL"
    static let inRangeUpper = "inRangeUpperMgdL"
    static let tightLower = "tightRangeLowerMgdL"
    static let tightUpper = "tightRangeUpperMgdL"
    /// The Nightscout site address (not a secret). The token is in the Keychain only.
    static let nightscoutSite = "nightscoutSiteURL"
    static let freshnessWarningMinutes = "freshnessWarningMinutes"
    static let freshnessStaleMinutes = "freshnessStaleMinutes"
    static let pollingSeconds = "pollingSeconds"
    /// Live chart without the legend and the "No data" labels (ADR 0006). Off by default.
    static let conciseChart = "conciseChart"
    /// Live chart: a dot on each reading in the 3 h view, and the values of the highest and lowest
    /// reading (ADR 0006). Both on by default.
    static let readingDots = "chartReadingDots"
    static let highLowValues = "chartHighLowValues"
    /// Vertical scale of the Live chart (ADR 0006): automatic by default, or one of two fixed scales.
    static let chartScale = "chartScale"
    /// Time labels of the Live chart (ADR 0006): clock hours by default, or hours from the current reading.
    static let chartTime = "chartTime"
    /// Analysis time windows and meal options (ADR 0009).
    static let timeWindows = "analysisTimeWindows"
    static let mealOptions = "analysisMealOptions"
    /// Insulin type for the estimate of insulin on board (ADR 0010).
    static let insulinType = "insulinType"
}
