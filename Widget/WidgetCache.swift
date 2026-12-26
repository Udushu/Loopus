import CryptoKit
import Domain
import Foundation

/// The widget's own last fetch, in the widget's own container (ADR 0019). Used when a fetch fails, so the
/// widget shows the last reading and Loop report it had, which the stale rule soon marks. Excluded from backup and
/// protected until first unlock, like the app's cache. The site is kept only as a hash.
enum WidgetCache {
    /// The readings and Loop's newest report, as last fetched.
    struct Contents {
        var samples: [GlucoseSample]
        var loop: LoopReport?
    }

    private struct Stored: Codable {
        var siteHash: String
        var samples: [GlucoseSample]
        /// Absent in a cache written before the widget showed Loop's values.
        var loop: LoopReport?
    }

    private static var file: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            .appendingPathComponent("WidgetCache", isDirectory: true) else { return nil }
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = dir
            try? url.setResourceValues(values)
        }
        return dir.appendingPathComponent("glance.json")
    }

    private static func hash(_ site: URL) -> String {
        SHA256.hash(data: Data(site.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// What is cached for this site, or nil (another site, nothing cached, or unreadable).
    static func load(site: URL) -> Contents? {
        guard let file, let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.siteHash == hash(site) else { return nil }
        return Contents(samples: stored.samples, loop: stored.loop)
    }

    static func save(_ contents: Contents, site: URL) {
        let stored = Stored(siteHash: hash(site), samples: contents.samples, loop: contents.loop)
        guard let file, let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// After a disconnect: the widget keeps no reading of a site that is no longer connected.
    static func clear() {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
