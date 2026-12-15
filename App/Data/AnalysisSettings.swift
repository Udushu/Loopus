import AnalyticsCore
import Domain
import Foundation
import Observation

/// The user's time windows and meal options. Display preferences, not health data, so they are in
/// `UserDefaults`. Stored values that cannot be used fall back to the defaults.
@MainActor
@Observable
final class AnalysisSettings {
    private(set) var windows: [TimeWindow]
    var mealOptions: MealOptions {
        didSet { Self.write(mealOptions, SettingsKey.mealOptions) }
    }

    init() {
        windows = Self.read([TimeWindow].self, SettingsKey.timeWindows).map { Array($0.prefix(TimeWindow.maximumCount)) } ?? TimeWindow.defaults
        let stored = Self.read(MealOptions.self, SettingsKey.mealOptions)
        mealOptions = stored.flatMap { MealOptions(groupingMinutes: $0.groupingMinutes, observationHours: $0.observationHours) } ?? .default
    }

    var canAdd: Bool { windows.count < TimeWindow.maximumCount }

    /// Replaces the window with the same ID, or adds it.
    func save(_ window: TimeWindow) {
        if let i = windows.firstIndex(where: { $0.id == window.id }) {
            windows[i] = window
        } else if canAdd {
            windows.append(window)
        }
        Self.write(windows, SettingsKey.timeWindows)
    }

    func remove(_ id: UUID) {
        windows.removeAll { $0.id == id }
        Self.write(windows, SettingsKey.timeWindows)
    }

    func restoreDefaults() {
        windows = TimeWindow.defaults
        UserDefaults.standard.removeObject(forKey: SettingsKey.timeWindows)
    }

    private static func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func write<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}
