import Domain
import Foundation
import Testing
@testable import AnalyticsCore

// Rules of ADR 0018. Synthetic data only.

private let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func ago(h: Double = 0, min: Double = 0) -> Date { now.addingTimeInterval(-h * 3600 - min * 60) }

private func inputs(
    pumpAt: Date? = ago(min: 3), reservoir: Double? = nil, manufacturer: String? = "Insulet", message: String? = nil,
    last: ReservoirReading? = nil, changes: [Date] = [ago(h: 30)], covered: HalfOpenDateInterval? = HalfOpenDateInterval(start: ago(h: 500), end: now)
) -> PodStatusInputs {
    PodStatusInputs(
        pump: pumpAt.map { PumpReport(at: $0, reservoirUnits: reservoir, manufacturer: manufacturer, message: message) },
        lastReservoir: last,
        siteChanges: changes.enumerated().map { LoggedEvent(id: "s\($0.offset)", at: $0.element, kind: .siteChange) },
        covered: covered)
}

@Suite("Pod status (ADR 0018)")
struct PodStatusTests {
    // MARK: Reservoir

    @Test func aReportedNumberIsShownAsReported() {
        let s = PodStatus(inputs(reservoir: 32), now: now)
        #expect(s.reservoir == .units(32, at: ago(min: 3), isRecent: true))
        // Zero is a value, not missing.
        #expect(PodStatus(inputs(reservoir: 0), now: now).reservoir == .units(0, at: ago(min: 3), isRecent: true))
    }

    /// Loop sends no number above 50 U: the root cause of "not reported".
    @Test func noNumberSinceThePodChangeIsAbove50() {
        #expect(PodStatus(inputs(), now: now).reservoir == .above(50))
        // The number of the pod before does not count.
        let old = ReservoirReading(at: ago(h: 31), units: 4)
        #expect(PodStatus(inputs(last: old), now: now).reservoir == .above(50))
    }

    /// Loop leaves the number out when it is older than 15 minutes, also on a nearly empty pod.
    @Test func theLastNumberOfThisPodIsKeptWithItsTime() {
        let last = ReservoirReading(at: ago(h: 2), units: 12)
        #expect(PodStatus(inputs(last: last), now: now).reservoir == .units(12, at: ago(h: 2), isRecent: false))
        // Also without recent uploads.
        #expect(PodStatus(inputs(pumpAt: ago(h: 2), reservoir: 12, last: last), now: now).reservoir
            == .units(12, at: ago(h: 2), isRecent: false))
    }

    /// Loop repeats a number for up to 15 minutes, so one right after a change is the old pod's.
    @Test func aNumberRightAfterTheChangeBelongsToTheOldPod() {
        let change = ago(min: 10)
        let last = ReservoirReading(at: ago(min: 3), units: 4)
        #expect(PodStatus(inputs(reservoir: 4, last: last, changes: [change]), now: now).reservoir == .above(50))
        // Seen later, it is still the old pod's.
        let late = ReservoirReading(at: ago(h: 29, min: 50), units: 4)
        #expect(PodStatus(inputs(last: late), now: now).reservoir == .above(50))
        // Before the upload that follows the change, nothing is known about the new pod.
        #expect(PodStatus(inputs(pumpAt: ago(min: 12), reservoir: 4, changes: [change]), now: now).reservoir == .notReported)
    }

    @Test func above50NeedsEvidence() {
        func reservoir(_ i: PodStatusInputs) -> PodStatus.Reservoir { PodStatus(i, now: now).reservoir }
        #expect(reservoir(inputs(pumpAt: nil)) == .notReported)
        #expect(reservoir(inputs(pumpAt: ago(min: 16))) == .notReported)          // old upload
        #expect(reservoir(inputs(message: "Signal Loss")) == .notReported)        // Loop reports a problem
        #expect(reservoir(inputs(manufacturer: "Medtronic")) == .notReported)     // not an Omnipod
        #expect(reservoir(inputs(manufacturer: nil)) == .notReported)
        #expect(reservoir(inputs(changes: [])) == .notReported)                   // pod start unknown
        #expect(reservoir(inputs(changes: [ago(h: 81)])) == .notReported)         // a later change is missing
        #expect(reservoir(inputs(covered: nil)) == .notReported)
        // Uploads since the change, or the newest ones, not downloaded yet.
        #expect(reservoir(inputs(covered: HalfOpenDateInterval(start: ago(h: 24), end: now))) == .notReported)
        #expect(reservoir(inputs(covered: HalfOpenDateInterval(start: ago(h: 500), end: ago(h: 1)))) == .notReported)
    }

    @Test func aNumberFromAnUnknownPodIsNotKept() {
        let last = ReservoirReading(at: ago(h: 2), units: 12)
        #expect(PodStatus(inputs(last: last, changes: []), now: now).reservoir == .notReported)
    }

    @Test func otherPumpsShowOnlyWhatTheyReport() {
        let s = PodStatus(inputs(reservoir: 140, manufacturer: "Medtronic", changes: [ago(min: 5)]), now: now)
        #expect(s.reservoir == .units(140, at: ago(min: 3), isRecent: true))
        #expect(s.expiry == nil)
    }

    // MARK: Expiry

    @Test func expiryIs72HoursAfterTheNewestChange() throws {
        let e = try #require(PodStatus(inputs(changes: [ago(h: 100), ago(h: 30)]), now: now).expiry)
        #expect(e.expiresAt == ago(h: -42))
        #expect(e.stopsAt == ago(h: -50))
        #expect(e.remaining == 42 * 3600)
        #expect(!e.isExpired)
    }

    @Test func after72HoursThePodIsExpiredUntil80() throws {
        let edge = try #require(PodStatus(inputs(changes: [ago(h: 72)]), now: now).expiry)
        #expect(edge.isExpired && edge.remaining == 0)
        let e = try #require(PodStatus(inputs(changes: [ago(h: 79)]), now: now).expiry)
        #expect(e.isExpired && e.stopsAt == ago(h: -1))
        // No pod runs longer, so a later change was not uploaded.
        #expect(PodStatus(inputs(changes: [ago(h: 80)]), now: now).expiry == nil)
    }

    @Test func expiryNeedsAPastChange() {
        #expect(PodStatus(inputs(changes: []), now: now).expiry == nil)
        #expect(PodStatus(inputs(changes: [ago(h: -1)]), now: now).expiry == nil)
        // A change dated in the future does not hide the real one.
        #expect(PodStatus(inputs(changes: [ago(h: 30), ago(h: -1)]), now: now).expiry?.expiresAt == ago(h: -42))
        #expect(PodStatus(inputs(pumpAt: nil), now: now).expiry == nil) // pump type unknown
    }

    // MARK: Message

    @Test func theMessageIsShownOnlyWhileRecent() {
        #expect(PodStatus(inputs(message: " No Insulin "), now: now).message == "No Insulin")
        #expect(PodStatus(inputs(message: " "), now: now).message == nil)
        #expect(PodStatus(inputs(pumpAt: ago(h: 1), message: "No Insulin"), now: now).message == nil)
    }
}
