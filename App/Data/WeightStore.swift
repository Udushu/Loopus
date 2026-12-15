import Domain
import Foundation
import Observation

/// Body weights the user typed, for units per kg per day (spec I02, ADR 0008). Health data: kept in one
/// file with complete file protection, left out of backups, never sent or exported. Weights typed in
/// demo mode stay in memory, apart from the real ones.
@MainActor
@Observable
final class WeightStore {
    private(set) var saved: [WeightEntry] = []
    private(set) var demo: [WeightEntry] = []
    /// Set when the file could not be read or written. Nothing is overwritten after a failed read.
    private(set) var failure: String?
    @ObservationIgnored private var isLoaded = false

    func entries(isDemo: Bool) -> [WeightEntry] { isDemo ? demo : saved }

    /// Reads the file once. Called when the Insulin tab appears, so the phone is unlocked.
    func load() {
        guard !isLoaded else { return }
        do {
            let url = try Self.fileURL()
            if FileManager.default.fileExists(atPath: url.path) {
                saved = try JSONDecoder().decode([WeightEntry].self, from: Data(contentsOf: url))
            }
            isLoaded = true
            failure = nil
        } catch {
            failure = "Saved weights could not be read."
        }
    }

    /// One weight per local day: a new one for the same day replaces the old one.
    func add(_ entry: WeightEntry, isDemo: Bool) {
        if !isDemo { load() }
        var list = entries(isDemo: isDemo).filter { !Calendar.current.isDate($0.effectiveFrom, inSameDayAs: entry.effectiveFrom) }
        list.append(entry)
        replace(list, isDemo: isDemo)
    }

    func remove(_ id: UUID, isDemo: Bool) {
        replace(entries(isDemo: isDemo).filter { $0.id != id }, isDemo: isDemo)
    }

    private func replace(_ list: [WeightEntry], isDemo: Bool) {
        let sorted = list.sorted { $0.effectiveFrom > $1.effectiveFrom }
        if isDemo {
            demo = sorted
            return
        }
        guard isLoaded else { return }
        do {
            let url = try Self.fileURL()
            if sorted.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try JSONEncoder().encode(sorted).write(to: url, options: [.atomic, .completeFileProtection])
            }
            saved = sorted
            failure = nil
        } catch {
            failure = "The change could not be saved."
        }
    }

    private static func fileURL() throws -> URL {
        var folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("LoopusPersonal", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The whole folder is excluded, so a rewritten file stays excluded.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder.appendingPathComponent("weights.json")
    }
}
