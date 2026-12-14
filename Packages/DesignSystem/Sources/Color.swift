import Foundation

/// An sRGB colour parsed from a `#RRGGBB` hex string. Pure Foundation, so it can be tested on Linux.
public struct RGB: Sendable, Hashable, CustomStringConvertible {
    /// sRGB components in 0...1.
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// Parses `#RRGGBB` or `RRGGBB`. Traps on malformed input: every token is a compile-time constant.
    public init(hex: String) {
        guard let parsed = RGB.parse(hex) else {
            preconditionFailure("Invalid hex colour: \(hex)")
        }
        self = parsed
    }

    public static func parse(_ hex: String) -> RGB? {
        var s = Substring(hex)
        if s.hasPrefix("#") { s = s.dropFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        return RGB(
            r: Double((value >> 16) & 0xFF) / 255,
            g: Double((value >> 8) & 0xFF) / 255,
            b: Double(value & 0xFF) / 255
        )
    }

    public var hex: String {
        let ri = Int((r * 255).rounded()), gi = Int((g * 255).rounded()), bi = Int((b * 255).rounded())
        return "#" + [ri, gi, bi].map { String($0, radix: 16, uppercase: true).leftPadded(to: 2) }.joined()
    }

    public var description: String { hex }

    /// WCAG 2.x relative luminance.
    public var relativeLuminance: Double {
        func channel(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}

/// WCAG 2.x contrast ratio, 1...21. Order of the arguments does not matter.
public func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
    let la = a.relativeLuminance, lb = b.relativeLuminance
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: "0", count: width - count) + self
    }
}
