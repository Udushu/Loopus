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

/// How far apart two colours look: distance in OKLab × 100. With a `vision`, as seen with that colour
/// blindness (Machado, Oliveira and Fernandes 2009, full severity).
private func difference(_ a: RGB, _ b: RGB, vision: [[Double]]? = nil) -> Double {
    func lab(_ c: RGB) -> [Double] {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        var x = [linear(c.r), linear(c.g), linear(c.b)]
        func times(_ m: [[Double]], _ v: [Double]) -> [Double] {
            m.map { row in row[0] * v[0] + row[1] * v[1] + row[2] * v[2] }
        }
        if let vision { x = times(vision, x).map { min(max($0, 0), 1) } }
        let lms = times([[0.4122214708, 0.5363325363, 0.0514459929],
                         [0.2119034982, 0.6806995451, 0.1073969566],
                         [0.0883024619, 0.2817188376, 0.6299787005]], x).map { cbrt($0) }
        return times([[0.2104542553, 0.7936177850, -0.0040720468],
                      [1.9779984951, -2.4285922050, 0.4505937099],
                      [0.0259040371, 0.7827717662, -0.8086757660]], lms)
    }
    let p = lab(a), q = lab(b)
    let squares: [Double] = zip(p, q).map { ($0 - $1) * ($0 - $1) }
    return 100 * squares.reduce(0, +).squareRoot()
}

private let redBlind = [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
private let greenBlind = [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]

@Suite("Chart line colours")
struct ChartLineTests {
    private func expectApart(_ a: RGB, _ b: RGB, _ what: String) {
        #expect(difference(a, b) >= 15, "\(what): \(a) and \(b)")
        for vision in [redBlind, greenBlind] {
            #expect(difference(a, b, vision: vision) >= 8, "\(what), colour blind: \(a) and \(b)")
        }
    }

    @Test(arguments: ColorMode.allCases)
    func highAndLowAreToldApart(mode: ColorMode) {
        expectApart(ChartLineTokens.above.value(mode), ChartLineTokens.below.value(mode), "\(mode) high and low")
    }

    @Test(arguments: ColorMode.allCases)
    func daysAreToldApart(mode: ColorMode) {
        let days = ChartLineTokens.days.map { $0.value(mode) }
        #expect(days.count == 3)
        expectApart(days[0], days[1], "\(mode) days 1 and 2")
        expectApart(days[0], days[2], "\(mode) days 1 and 3")
        expectApart(days[1], days[2], "\(mode) days 2 and 3")
    }

    @Test(arguments: paletteModes)
    func linesReadOnEveryPalette(palette: PaletteID, mode: ColorMode) {
        let t = palette.tokens.tokens(mode)
        let days = ChartLineTokens.days.map { $0.value(mode) }
        for line in [ChartLineTokens.above.value(mode), ChartLineTokens.below.value(mode)] + days {
            for surface in [t.ground, t.range] {
                #expect(contrastRatio(line, surface) >= 3, "\(palette) \(mode) \(line) on \(surface)")
            }
            expectApart(line, t.ink, "\(palette) \(mode) line and ink")
        }
        // Only a forecast crosses the tight range in the high or low colour. It is dashed, and Eventual
        // says the same in words, so a little less contrast is accepted there.
        for line in [ChartLineTokens.above.value(mode), ChartLineTokens.below.value(mode)] {
            #expect(contrastRatio(line, t.tight) >= 2.5, "\(palette) \(mode) \(line) on the tight range")
        }
    }
}
