import Domain
import Foundation

/// A short note the owner wrote about one cycle (ADR 0017, PR 6). The owner's words: never read by a
/// calculation, never sent, never exported unless the owner asks for it in that export.
public struct ReplayNote: Sendable, Hashable, Codable, Identifiable {
    public static let maxLength = 500

    public let id: UUID
    /// The site's opaque scope (`ReplaySource.scope`), never the address.
    public let site: String
    /// The cycle's anchor: its time, its kind and the device that uploaded it. Not the opaque record ID, which can
    /// change when the cache is synced again.
    public let anchorAt: Date
    public let kind: String
    public let sourceDiscriminator: String?
    public let text: String
    public let writtenAt: Date

    public init(id: UUID = UUID(), site: String, anchor: ReplayAnchor, text: String, writtenAt: Date) {
        self.id = id
        self.site = site
        self.anchorAt = anchor.anchorAt
        self.kind = anchor.kind.rawValue
        self.sourceDiscriminator = anchor.sourceDiscriminator
        self.text = text
        self.writtenAt = writtenAt
    }

    public func belongs(to anchor: ReplayAnchor, site: String) -> Bool {
        self.site == site && anchorAt == anchor.anchorAt && kind == anchor.kind.rawValue
            && sourceDiscriminator == anchor.sourceDiscriminator
    }

    /// The text as it is saved: trimmed, at most `maxLength` characters. Nil when nothing is left.
    public static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxLength))
    }
}

/// All notes, of every site. Pure value logic; the app keeps it in a protected file.
public struct ReplayNoteBook: Sendable, Hashable, Codable {
    public private(set) var notes: [ReplayNote]

    public init(notes: [ReplayNote] = []) {
        self.notes = notes
    }

    /// The note of a cycle on a site. Another site's note is never returned.
    public func note(for anchor: ReplayAnchor, site: String) -> ReplayNote? {
        notes.first { $0.belongs(to: anchor, site: site) }
    }

    /// The notes of a site with an anchor in `interval`, oldest first.
    public func notes(site: String, in interval: HalfOpenDateInterval) -> [ReplayNote] {
        notes.filter { $0.site == site && interval.contains($0.anchorAt) }.sorted { ($0.anchorAt, $0.writtenAt) < ($1.anchorAt, $1.writtenAt) }
    }

    /// Sets the cycle's note; blank text removes it. One note per cycle.
    public mutating func set(_ text: String, for anchor: ReplayAnchor, site: String, at now: Date) {
        notes.removeAll { $0.belongs(to: anchor, site: site) }
        if let cleaned = ReplayNote.cleaned(text) {
            notes.append(ReplayNote(site: site, anchor: anchor, text: cleaned, writtenAt: now))
        }
    }

    public mutating func remove(for anchor: ReplayAnchor, site: String) {
        notes.removeAll { $0.belongs(to: anchor, site: site) }
    }

    /// Drops every note of a site.
    public mutating func removeAll(site: String) {
        notes.removeAll { $0.site == site }
    }
}
