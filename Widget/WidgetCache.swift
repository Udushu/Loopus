import CryptoKit
import Domain
import Foundation

/// The widget's own last fetch, in the widget's own container (ADR 0019). Used when a fetch fails, so the
/// widget shows the last reading it had, which the stale rule soon marks. Excluded from backup and
/// protected until first unlock, like the app's cache. The site is kept only as a hash.
enum WidgetCache {
    private struct Stored: Codable {
        var siteHash: String
        var samples: [GlucoseSample]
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

    /// The cached readings of this site, or nil (another site, nothing cached, or unreadable).
    static func load(site: URL) -> [GlucoseSample]? {
        guard let file, let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.siteHash == hash(site) else { return nil }
        return stored.samples
    }

    static func save(_ samples: [GlucoseSample], site: URL) {
        guard let file, let data = try? JSONEncoder().encode(Stored(siteHash: hash(site), samples: samples)) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// After a disconnect: the widget keeps no reading of a site that is no longer connected.
    static func clear() {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
