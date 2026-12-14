import Foundation
import Testing
@testable import DesignSystem

@Suite("Colour maths")
struct ColorMathTests {
    @Test func parsesHex() {
        let c = RGB(hex: "#4F7559")
        #expect(c.hex == "#4F7559")
        #expect(RGB.parse("4f7559")?.hex == "#4F7559")
        #expect(RGB.parse("#12345") == nil)
        #expect(RGB.parse("#GGGGGG") == nil)
    }

    @Test func contrastMatchesWCAGReference() {
        let black = RGB(hex: "#000000"), white = RGB(hex: "#FFFFFF")
        #expect(abs(contrastRatio(black, white) - 21) < 1e-9)
        #expect(abs(contrastRatio(white, white) - 1) < 1e-9)
        // #777777 on white is the well-known 4.48:1 case.
        #expect(abs(contrastRatio(RGB(hex: "#777777"), white) - 4.48) < 0.01)
    }
}

/// Every palette in both modes.
private let paletteModes: [(PaletteID, ColorMode)] = PaletteID.allCases.flatMap { p in ColorMode.allCases.map { (p, $0) } }

@Suite("Palettes")
struct PaletteTests {

    @Test func defaultIsSage() {
        #expect(PaletteID.default == .sage)
    }

    @Test func sageEqualsDesignMDFrontmatter() {
        let t = PaletteID.sage.tokens
        #expect(t.light.ground.hex == "#EEF0EC")
        #expect(t.light.accent.hex == "#4F7559")
        #expect(t.dark.ground.hex == "#0D1315")
        #expect(t.dark.accent.hex == "#93B79D")
    }

    @Test(arguments: paletteModes)
    func secondaryTextAndAccentReachAA(palette: PaletteID, mode: ColorMode) {
        let t = palette.tokens.tokens(mode)
        for surface in [t.ground, t.plate] {
            #expect(contrastRatio(t.ink2, surface) >= 4.5, "\(palette) \(mode) ink2 on \(surface)")
            #expect(contrastRatio(t.accent, surface) >= 4.5, "\(palette) \(mode) accent on \(surface)")
        }
        #expect(contrastRatio(t.ink, t.ground) >= 7, "\(palette) \(mode) ink on ground")
    }

    @Test(arguments: paletteModes)
    func rangeTintsStayVisible(palette: PaletteID, mode: ColorMode) {
        let t = palette.tokens.tokens(mode)
        #expect(t.tight != t.range)
        #expect(contrastRatio(t.range, t.ground) > 1.05)
        #expect(contrastRatio(t.tight, t.range) > 1.05)
    }

    @Test(arguments: paletteModes)
    func lowAndHighReadOnEveryPalette(palette: PaletteID, mode: ColorMode) {
        let t = palette.tokens.tokens(mode)
        for surface in [t.ground, t.plate] {
            #expect(contrastRatio(GlucoseMeaningTokens.low.value(mode), surface) >= 4.5)
            #expect(contrastRatio(GlucoseMeaningTokens.high.value(mode), surface) >= 4.5)
        }
    }

    @Test func lowAndHighAreFixed() {
        // Meaning colours are not part of a palette, so they cannot differ between palettes.
        #expect(GlucoseMeaningTokens.low.light.hex == "#8E4A3E")
        #expect(GlucoseMeaningTokens.low.dark.hex == "#D69384")
        #expect(GlucoseMeaningTokens.high.light.hex == "#7A6230")
        #expect(GlucoseMeaningTokens.high.dark.hex == "#CDB17A")
        for p in PaletteID.allCases {
            for mode in ColorMode.allCases {
                let t = p.tokens.tokens(mode)
                #expect(![t.ground, t.plate, t.ink, t.ink2, t.hair, t.accent, t.accentSoft, t.range, t.tight]
                    .contains(GlucoseMeaningTokens.low.value(mode)))
            }
        }
    }

    @Test func paletteIDRoundTripsThroughStorage() {
        for p in PaletteID.allCases {
            #expect(PaletteID(rawValue: p.rawValue) == p)
        }
        #expect(PaletteID(rawValue: "neon") == nil)
    }
}
