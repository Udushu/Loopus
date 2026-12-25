import Foundation

/// Light or dark version of a token. Appearance picks which one is shown.
public enum ColorMode: String, CaseIterable, Sendable {
    case light
    case dark
}

/// A colour with a light and a dark value (DESIGN.md, The Night Plate Rule).
public struct ModeColor: Sendable, Hashable {
    public let light: RGB
    public let dark: RGB

    public init(light: String, dark: String) {
        self.light = RGB(hex: light)
        self.dark = RGB(hex: dark)
    }

    public func value(_ mode: ColorMode) -> RGB {
        mode == .light ? light : dark
    }
}

/// The tokens a palette may change: neutrals, accent and range tints.
public struct TokenSet: Sendable, Hashable {
    /// Screen background.
    public let ground: RGB
    /// Grouped lists, sheets, the selected segment.
    public let plate: RGB
    /// Primary text and the observed glucose line.
    public let ink: RGB
    /// Secondary text, units and plate labels.
    public let ink2: RGB
    /// Every one-pixel rule.
    public let hair: RGB
    /// Freshness ring, selected tab, actions, toggles.
    public let accent: RGB
    /// Ring track and quiet chart marks.
    public let accentSoft: RGB
    /// The user's in range, shaded lightly behind charts.
    public let range: RGB
    /// The user's tight range, shaded darker on top of the in range.
    public let tight: RGB

    public init(ground: String, plate: String, ink: String, ink2: String, hair: String,
                accent: String, accentSoft: String, range: String, tight: String) {
        self.ground = RGB(hex: ground)
        self.plate = RGB(hex: plate)
        self.ink = RGB(hex: ink)
        self.ink2 = RGB(hex: ink2)
        self.hair = RGB(hex: hair)
        self.accent = RGB(hex: accent)
        self.accentSoft = RGB(hex: accentSoft)
        self.range = RGB(hex: range)
        self.tight = RGB(hex: tight)
    }
}

/// A palette: a light and a dark `TokenSet`.
public struct PaletteTokens: Sendable, Hashable {
    public let light: TokenSet
    public let dark: TokenSet

    public func tokens(_ mode: ColorMode) -> TokenSet {
        mode == .light ? light : dark
    }
}

/// Low and high colours. The same in every palette (DESIGN.md, The Fixed Meaning Rule).
public enum GlucoseMeaningTokens {
    public static let low = ModeColor(light: "#8E4A3E", dark: "#D69384")
    public static let lowWash = ModeColor(light: "#EAD5CE", dark: "#3A2521")
    public static let high = ModeColor(light: "#7A6230", dark: "#CDB17A")
    public static let highWash = ModeColor(light: "#ECE3CC", dark: "#352E20")
}

/// Colours for lines in charts (ADR 0019). The same in every palette, so a colour never changes its meaning.
/// Rust and ochre are too close to each other for a thin line, so high and low have clearer versions here.
/// For lines and marks only: words keep `GlucoseMeaningTokens`, which has the contrast that text needs.
public enum ChartLineTokens {
    /// Glucose above the user's range.
    public static let above = ModeColor(light: "#A66E00", dark: "#E9B44C")
    /// Glucose below the user's range.
    public static let below = ModeColor(light: "#A61C28", dark: "#EF5B55")
    /// Whole days compared with each other, most alike first: blue, plum, green. Here colour names a day,
    /// so none of them is close to the high or low colour. Each line also has its own dash.
    public static let days = [
        ModeColor(light: "#1F68BC", dark: "#4AA3E6"),
        ModeColor(light: "#A23E7C", dark: "#D46BAA"),
        ModeColor(light: "#26730E", dark: "#55A144"),
    ]
}

/// The five palettes of Settings › Palette. Values copied from `PALETTES` in `mocks/screens.html`
/// and `.impeccable/design.json`; Sage equals the DESIGN.md frontmatter.
public enum PaletteID: String, CaseIterable, Codable, Sendable, Identifiable {
    case sage
    case harbour
    case heather
    case dune
    case graphite

    public static let `default`: PaletteID = .sage

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .sage: "Sage"
        case .harbour: "Harbour"
        case .heather: "Heather"
        case .dune: "Dune"
        case .graphite: "Graphite"
        }
    }

    /// One-line description for the palette list.
    public var note: String {
        switch self {
        case .sage: "From the logo ring. Default."
        case .harbour: "Cool slate and sea mist."
        case .heather: "Grey violet, like dusk on moorland."
        case .dune: "Warm sand and juniper."
        case .graphite: "Almost monochrome. The quietest."
        }
    }

    public var tokens: PaletteTokens {
        switch self {
        case .sage:
            PaletteTokens(
                light: TokenSet(ground: "#EEF0EC", plate: "#F7F8F5", ink: "#1B2629", ink2: "#55625D", hair: "#C6CDC7",
                                accent: "#4F7559", accentSoft: "#7F9C86", range: "#DCE3DB", tight: "#C2CFC3"),
                dark: TokenSet(ground: "#0D1315", plate: "#151D20", ink: "#E3E8E4", ink2: "#9AA6A0", hair: "#2A3538",
                               accent: "#93B79D", accentSoft: "#5F7F68", range: "#16211D", tight: "#25392E"))
        case .harbour:
            PaletteTokens(
                light: TokenSet(ground: "#ECEFF1", plate: "#F6F8F9", ink: "#1A2530", ink2: "#53606B", hair: "#C4CCD2",
                                accent: "#46657F", accentSoft: "#7D93A6", range: "#D9E1E7", tight: "#BECBD6"),
                dark: TokenSet(ground: "#0C1217", plate: "#141C23", ink: "#E2E7EB", ink2: "#98A4AE", hair: "#28333C",
                               accent: "#8FAAC2", accentSoft: "#5A7187", range: "#141F28", tight: "#21313E"))
        case .heather:
            PaletteTokens(
                light: TokenSet(ground: "#EFEEF1", plate: "#F8F7F9", ink: "#221F2B", ink2: "#5D5868", hair: "#CBC7D1",
                                accent: "#685A7C", accentSoft: "#9488A5", range: "#E1DDE7", tight: "#CCC4D7"),
                dark: TokenSet(ground: "#121016", plate: "#1A1720", ink: "#E7E4EB", ink2: "#A39DAD", hair: "#302B38",
                               accent: "#B3A5C6", accentSoft: "#75688A", range: "#1E1A27", tight: "#312940"))
        case .dune:
            PaletteTokens(
                light: TokenSet(ground: "#F1EEE8", plate: "#F9F7F3", ink: "#2A2620", ink2: "#645D52", hair: "#D3CCC0",
                                accent: "#5F6B48", accentSoft: "#939C7E", range: "#E4E2D6", tight: "#D0D1BE"),
                dark: TokenSet(ground: "#14120F", plate: "#1D1A16", ink: "#EAE6DF", ink2: "#A8A196", hair: "#36312A",
                               accent: "#AEB892", accentSoft: "#737C5C", range: "#1D1E16", tight: "#2C2F21"))
        case .graphite:
            PaletteTokens(
                light: TokenSet(ground: "#EEEEED", plate: "#F8F8F7", ink: "#1E1F21", ink2: "#5B5D60", hair: "#CACBCB",
                                accent: "#3F4A52", accentSoft: "#81888D", range: "#E0E1E1", tight: "#C9CBCC"),
                dark: TokenSet(ground: "#0F1011", plate: "#18191B", ink: "#E6E6E5", ink2: "#A0A2A4", hair: "#2E3033",
                               accent: "#B9C1C7", accentSoft: "#6C7378", range: "#191B1D", tight: "#282B2E"))
        }
    }
}
