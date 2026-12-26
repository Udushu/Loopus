import Foundation
import Testing
@testable import AnalyticsCore
import Domain

// The owner's notes and the cycle export (ADR 0017, PR 6). Synthetic data only.

private let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

private func anchor(_ minutes: Double, _ kind: ReplayAnchorKind = .reportedCycle, device: String? = "loop://synthetic-a") -> ReplayAnchor {
    ReplayAnchor(sourceID: "opaque-\(Int(minutes))", anchorAt: at(minutes), uploadedAt: at(minutes + 0.3), kind: kind, sourceDiscriminator: device)
}

@Suite("Cycle replay: my notes (ADR 0017)")
struct ReplayNoteBookTests {
    /// RP22: a note on site A is not seen on site B, and goes when site A is cleared.
    @Test func rp22NotesStayWithTheirSiteAndCycle() {
        var book = ReplayNoteBook()
        book.set("  Sensor changed just before  ", for: anchor(0), site: "site-a", at: at(5))
        #expect(book.note(for: anchor(0), site: "site-a")?.text == "Sensor changed just before")
        #expect(book.note(for: anchor(0), site: "site-b") == nil)
        // Same time, another device or an upload-only anchor: another cycle.
        #expect(book.note(for: anchor(0, device: "loop://synthetic-b"), site: "site-a") == nil)
        #expect(book.note(for: anchor(0, .uploadOnly), site: "site-a") == nil)
        // The opaque record ID is not the key: a cycle synced again under a new ID keeps its note.
        let resynced = ReplayAnchor(sourceID: "new-id", anchorAt: at(0), uploadedAt: at(0.3), kind: .reportedCycle,
                                    sourceDiscriminator: "loop://synthetic-a")
        #expect(book.note(for: resynced, site: "site-a") != nil)

        book.set("Second", for: anchor(0), site: "site-a", at: at(6))
        #expect(book.notes.count == 1 && book.notes[0].text == "Second") // one note per cycle
        book.set("On B", for: anchor(0), site: "site-b", at: at(6))
        book.removeAll(site: "site-a")
        #expect(book.note(for: anchor(0), site: "site-a") == nil)
        #expect(book.note(for: anchor(0), site: "site-b")?.text == "On B")
        book.set("   ", for: anchor(0), site: "site-b", at: at(7)) // blank removes
        #expect(book.notes.isEmpty)
    }

    @Test func textIsTrimmedAndBounded() throws {
        #expect(ReplayNote.cleaned("\n \t") == nil)
        #expect(ReplayNote.cleaned(String(repeating: "a", count: 900))?.count == ReplayNote.maxLength)
        var book = ReplayNoteBook()
        book.set("x", for: anchor(10), site: "s", at: at(11))
        book.set("y", for: anchor(0), site: "s", at: at(12))
        let range = try #require(HalfOpenDateInterval(start: at(0), end: at(10)))
        #expect(book.notes(site: "s", in: range).map(\.text) == ["y"]) // end not included
        let decoded = try JSONDecoder().decode(ReplayNoteBook.self, from: JSONEncoder().encode(book))
        #expect(decoded == book)
    }
}

@Suite("Cycle replay: export (ADR 0017)")
struct ReplayExportTests {
    private static let secretHost = "private-host.example"

    private static func cycles() -> [ReplayExportCycle] {
        let a = anchor(0)
        let telemetry = ReplayTelemetry(
            sourceID: "opaque-0", uploadedAt: at(0.3), device: "loop://Someones-iPhone", hasLoop: true, loopAt: at(0),
            loopName: "Loop", loopVersion: "0.0.0-synthetic", iob: -0.35, iobAt: at(0), cob: nil, eventualMgdL: 140,
            enactedRate: 0.8, enactedDurationAsUploaded: 30, enactedAt: at(0.1), enactedReceived: true,
            failureReason: "Synthetic failure: could not reach https://\(secretHost)/api?token=abc", hasPump: true, suspended: false,
            forecast: .stored(spacingChecked: true))
        let forecast = ReplayForecast(sourceID: "opaque-0", startAt: at(-0.5), interval: 300, valuesMgdL: [110, 115, 120], intervalIsAssumed: true)
        let outcome = ReplayOutcome(horizonMinutes: 15, targetAt: at(15), forecastMgdL: 120, actualMgdL: 112, signedErrorMgdL: 8,
                                    method: .timeline, measuredAt: [at(15)], unavailable: nil)
        let missing = ReplayOutcome(horizonMinutes: 30, targetAt: at(30), forecastMgdL: nil, actualMgdL: nil, signedErrorMgdL: nil,
                                    method: nil, measuredAt: [], unavailable: .beyondForecast)
        let upload = ReplayTelemetry(sourceID: "opaque-7", uploadedAt: at(7), device: "loop://Someones-iPhone", hasLoop: true,
                                     failureReason: "Synthetic failure: pump did not respond")
        return [
            ReplayExportCycle(cycle: ReplayCycle(anchor: anchor(7, .uploadOnly), original: upload), forecast: nil, forecastRejected: false,
                              outcomes: [], note: nil),
            ReplayExportCycle(cycle: ReplayCycle(anchor: a, original: telemetry), forecast: forecast, forecastRejected: false,
                              outcomes: [outcome, missing], note: "My private note"),
        ]
    }

    private static func context(notes: Bool, synthetic: Bool = true) -> ReplayExport.Context {
        ReplayExport.Context(range: HalfOpenDateInterval(start: at(-60), end: at(60))!, timeZone: TimeZone(identifier: "Europe/Berlin")!,
                             generatedAt: at(90), isSynthetic: synthetic, displayUnit: .mmolL, coverage: nil, treatmentsCoverage: nil,
                             includeNotes: notes, isTruncated: false)
    }

    /// RP23: the expected rows, and nothing that identifies the site, the device or a record.
    @Test func rp23ExpectedRowsNoIdentifiers() throws {
        let files = ReplayExport.files(Self.cycles(), context: Self.context(notes: false))
        #expect(files.map { $0.name } == ["cycles", "forecasts", "outcomes", "summary"])
        let all = files.map { $0.text }.joined()
        for forbidden in ["opaque-", Self.secretHost, "token", "Someones-iPhone", "loop://", "My private note"] {
            #expect(!all.contains(forbidden), "Export contains \(forbidden)")
        }
        let cycles = try #require(files.first { $0.name == "cycles" }?.text).split(separator: "\r\n")
        #expect(cycles.count == 3) // header and two cycles, oldest first
        #expect(cycles[1].hasPrefix("2026-01-01T00:00:00Z,2026-01-01T01:00:00+01:00,reported cycle time,"))
        #expect(cycles[1].contains(",-0.35,2026-01-01T00:00:00Z,own time,,,,140,")) // negative IOB kept; missing COB empty, not 0
        #expect(cycles[1].contains("failure reported; text not shown")) // an address in a failure is never written
        #expect(cycles[2].contains("upload time, no cycle time") && cycles[2].contains("Synthetic failure: pump did not respond"))
        #expect(!cycles[0].contains("my_note"))

        let forecasts = try #require(files.first { $0.name == "forecasts" }?.text).split(separator: "\r\n")
        #expect(forecasts.count == 4)
        #expect(forecasts[1] == "2026-01-01T00:00:00Z,2025-12-31T23:59:30Z,-0.5,110,5-minute spacing assumed")
        let outcomes = try #require(files.first { $0.name == "outcomes" }?.text).split(separator: "\r\n")
        #expect(outcomes[1] == "2026-01-01T00:00:00Z,15,2026-01-01T00:15:00Z,120,112,8,glucose line,2026-01-01T00:15:00Z,")
        #expect(outcomes[2].hasSuffix(",,,,,,beyond the forecast"))
        let summary = try #require(files.first { $0.name == "summary" }?.text)
        #expect(summary.contains("synthetic,true") && summary.contains("my_notes,not included"))
        #expect(summary.contains("glucose_unit,mg/dL,shown in the app as mmol/L"))
    }

    /// RP22, RP23: notes only when the owner includes them in this export.
    @Test func rp23NotesOnlyOnRequest() throws {
        let files = ReplayExport.files(Self.cycles(), context: Self.context(notes: true, synthetic: false))
        let cycles = try #require(files.first { $0.name == "cycles" }?.text).split(separator: "\r\n")
        #expect(cycles[0].hasSuffix(",my_note"))
        #expect(cycles[1].hasSuffix(",My private note"))
        #expect(cycles[2].hasSuffix(",")) // the upload without a note: empty
        let summary = try #require(files.first { $0.name == "summary" }?.text)
        #expect(summary.contains("synthetic,false") && summary.contains("my_notes,included"))
    }

    @Test func formulaTextIsDefused() {
        #expect(ReplayExport.failure("=HYPERLINK(1)") == .text("=HYPERLINK(1)"))
        #expect(CSVExport.encode(ReplayExport.failure("=HYPERLINK(1)")) == "'=HYPERLINK(1)")
        #expect(ReplayExport.failure("  ") == .empty)
    }
}
