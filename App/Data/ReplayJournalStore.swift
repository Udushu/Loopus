import AnalyticsCore
import Domain
import Foundation
import Observation

/// The owner's notes on replayed cycles (ADR 0017, PR 6). Like the saved weights (ADR 0008): one file with complete
/// file protection, in a folder left out of backups, never sent. Scoped by site, and deleted when the site is
/// disconnected, so no note of one site is ever shown for another. Notes typed in demo mode stay in memory.
@MainActor
@Observable
final class ReplayJournalStore {
    private(set) var saved = ReplayNoteBook()
    private(set) var demo = ReplayNoteBook()
    /// Set when the file could not be read or written. Nothing is overwritten after a failed read.
    private(set) var failure: String?
    @ObservationIgnored private var isLoaded = false

    func book(isDemo: Bool) -> ReplayNoteBook { isDemo ? demo : saved }

    /// Reads the file once, when replay first needs it (the phone is unlocked then).
    func load() {
        guard !isLoaded else { return }
        do {
            let url = try Self.fileURL()
            if FileManager.default.fileExists(atPath: url.path) {
                saved = try JSONDecoder().decode(ReplayNoteBook.self, from: Data(contentsOf: url))
            }
            isLoaded = true
            failure = nil
        } catch {
            failure = "Saved notes could not be read."
        }
    }

    /// Sets the note of a cycle; blank text removes it.
    func set(_ text: String, for anchor: ReplayAnchor, site: String, isDemo: Bool) {
        if !isDemo { load() }
        var notes = book(isDemo: isDemo)
        notes.set(text, for: anchor, site: site, at: Date())
        replace(notes, isDemo: isDemo)
    }

    func remove(for anchor: ReplayAnchor, site: String, isDemo: Bool) {
        if !isDemo { load() }
        var notes = book(isDemo: isDemo)
        notes.remove(for: anchor, site: site)
        replace(notes, isDemo: isDemo)
    }

    /// On disconnect: every saved note goes, with the file (spec §7). Only one site is connected at a time.
    func deleteSaved() {
        saved = ReplayNoteBook()
        isLoaded = true
        do {
            let url = try Self.fileURL()
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            failure = nil
        } catch {
            failure = "Saved notes could not be deleted."
        }
    }

    private func replace(_ book: ReplayNoteBook, isDemo: Bool) {
        if isDemo {
            demo = book
            return
        }
        guard isLoaded else { return }
        do {
            let url = try Self.fileURL()
            if book.notes.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try JSONEncoder().encode(book).write(to: url, options: [.atomic, .completeFileProtection])
            }
            saved = book
            failure = nil
        } catch {
            failure = "The note could not be saved."
        }
    }

    private static func fileURL() throws -> URL {
        let folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LoopusPersonal", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The whole folder is excluded, so a rewritten file stays excluded.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = folder
        try excluded.setResourceValues(values)
        return folder.appendingPathComponent("replay-notes.json")
    }
}
