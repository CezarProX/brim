import Foundation

/// YouTube Music added to the Dock from Safari. Safari gives every such web app its own random bundle
/// id, so it is found by the site in its manifest. It plays through `com.apple.WebKit.GPU`; the
/// MediaRemote helper reports the web app's id instead. It has no scripting or queue: what it plays
/// and its transport controls go through MediaRemote only.
enum SafariWebApp {
    static let bundlePrefix = "com.apple.Safari.WebApp."
    /// Stands in while no such web app exists; it never matches a running app.
    static let missingID = bundlePrefix + "none"

    static var youtubeMusicBundleID: String { cache.value() }

    private static let cache = Cache()

    /// The id is asked for on every poll, so the folder is rescanned at most every 30 s.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var id = SafariWebApp.missingID
        private var scannedAt = Date.distantPast

        func value() -> String {
            lock.withLock {
                if Date().timeIntervalSince(scannedAt) > 30 {
                    scannedAt = Date()
                    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
                    id = SafariWebApp.find(host: "music.youtube.com", in: folder) ?? SafariWebApp.missingID
                }
                return id
            }
        }
    }

    static func find(host: String, in folder: URL) -> String? {
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for app in apps.sorted(by: { $0.path < $1.path }) where app.pathExtension == "app" {
            guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let id = info["CFBundleIdentifier"] as? String, id.hasPrefix(bundlePrefix),
                  let manifest = info["Manifest"] as? [String: Any],
                  let start = manifest["start_url"] as? String, URL(string: start)?.host == host else { continue }
            return id
        }
        return nil
    }
}
