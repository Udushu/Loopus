import Domain
import Foundation

/// The time of a cycle as the saved data describes it now (`replay.context` v1, ADR 0017): the profile then in
/// effect, its schedule, the logged override and temp basal. Reconstructed context, kept apart from what the
/// upload itself reported. Nothing here is a dose, a setting to change or proof of delivery.
public enum ReplayContextJoin {
    public static let policyID = "replay.context"
    public static let policyVersion = 1

    /// The profile versions by start time; of two with the same start, the one listed later. Versions without a
    /// start are left out: they cannot be placed in time.
    public static func ordered(_ profiles: [ReplayProfileVersion]) -> [ReplayProfileVersion] {
        profiles.enumerated()
            .filter { $0.element.profile.startAt != nil }
            .sorted { ($0.element.profile.startAt!, $0.offset) < ($1.element.profile.startAt!, $1.offset) }
            .map(\.element)
    }

    /// - Parameters:
    ///   - profiles: from `ordered(_:)`.
    ///   - treatmentsCovered: the time treatments were downloaded for, nil when not known.
    public static func context(at anchor: Date, profiles: [ReplayProfileVersion], log: TreatmentLog,
                               treatmentsCovered: HalfOpenDateInterval?) -> ReplayContext {
        let version = profiles.last { $0.profile.startAt! <= anchor }
        let provenance: ReplayContext.ProfileProvenance? = version.map { v in
            guard let uploaded = v.uploadedAt else { return .uploadTimeUnknown }
            return uploaded.timeIntervalSince(anchor) > ReplayBuilder.clockSkewTolerance ? .uploadedAfter : .uploadedBefore
        }
        let override = log.overrides.last { $0.isActive(at: anchor) }
        // The latest logged temp basal started at or before the anchor, if it was still running then.
        let temp = log.tempBasals.last { $0.start <= anchor }.flatMap { $0.plannedEnd > anchor ? $0 : nil }
        return ReplayContext(
            profile: version?.profile, profileUploadedAt: version?.uploadedAt, profileProvenance: provenance,
            scheduledBasal: version?.profile.scheduledBasal(at: anchor), target: version?.profile.target(at: anchor),
            override: override, loggedTempBasal: temp,
            treatmentsCovered: treatmentsCovered?.contains(anchor) ?? false
        )
    }

    /// The scheduled basal over `interval`, each part from the profile version then in effect. Empty before the
    /// first version: no later profile fills an earlier time.
    public static func scheduledSteps(_ profiles: [ReplayProfileVersion], in interval: HalfOpenDateInterval) -> [BasalTimeline.Step] {
        BasalReconstruction.scheduleSteps(ProfileHistory(profiles.map(\.profile)), in: interval)
    }

    /// The reported values in which `upload` differs from `original`. Neither is changed; nothing is merged.
    public static func differences(_ upload: ReplayTelemetry, from original: ReplayTelemetry) -> [ReplayField] {
        ReplayField.allCases.filter { field in
            switch field {
            case .iob: upload.iob != original.iob || upload.iobAt != original.iobAt
            case .cob: upload.cob != original.cob || upload.cobAt != original.cobAt
            case .eventual: upload.eventualMgdL != original.eventualMgdL
            case .forecast: upload.forecast != original.forecast
            case .command:
                upload.enactedRate != original.enactedRate || upload.enactedAt != original.enactedAt
                    || upload.enactedDurationAsUploaded != original.enactedDurationAsUploaded
                    || upload.enactedReceived != original.enactedReceived
            case .automaticBolus: upload.enactedBolusVolume != original.enactedBolusVolume
            case .failure: upload.failureReason != original.failureReason
            case .pump:
                upload.hasPump != original.hasPump || upload.suspended != original.suspended
                    || upload.bolusing != original.bolusing || upload.reservoir != original.reservoir
            }
        }
    }
}
