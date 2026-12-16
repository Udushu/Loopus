import BackgroundTasks
import Foundation

/// Asks iOS for an occasional background refresh, so Live is more up to date when the app opens (ADR 0013).
/// iOS decides if and when it runs: it can be hours late or never. Not monitoring, and never an alarm.
enum BackgroundRefresh {
    /// Also in `BGTaskSchedulerPermittedIdentifiers` (project.yml).
    static let identifier = "loopus.refresh"
    /// The earliest next run. A request, not a schedule.
    static let interval: TimeInterval = 15 * 60

    /// Replaces the pending request, or removes it when no site is connected.
    static func schedule(connected: Bool) {
        guard connected else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        // Fails when the user turned Background App Refresh off, and in the simulator. The app then
        // refreshes only while it is open.
        try? BGTaskScheduler.shared.submit(request)
    }
}
