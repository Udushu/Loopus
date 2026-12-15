import Foundation

/// The rapid-acting insulin in the pump, chosen by the user in Settings. Loop can upload a
/// name with each dose; Data check shows it, and it does not change this setting. Used only to estimate insulin on board (ADR 0010). It changes nothing in Loop.
public enum InsulinType: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {
    case fiasp
    case lyumjev
    case rapidActing

    public static let `default` = InsulinType.fiasp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fiasp: "Fiasp"
        case .lyumjev: "Lyumjev"
        case .rapidActing: "Humalog or NovoRapid"
        }
    }
}

/// Insulin on board as Loop reported it. Relative to the basal schedule: scheduled basal counts as zero,
/// so the value may be negative.
public struct ReportedIOB: Sendable, Hashable {
    /// The time the value is for.
    public let at: Date
    public let uploadedAt: Date
    public let units: Double

    public init(at: Date, uploadedAt: Date, units: Double) {
        self.at = at
        self.uploadedAt = uploadedAt
        self.units = units
    }
}
