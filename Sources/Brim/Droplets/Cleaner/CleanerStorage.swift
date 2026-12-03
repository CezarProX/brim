import CoreServices
import Foundation

/// What the Cleaner's overview shows: the startup volume's size and free space (read from the
/// volume itself), plus two measured categories. "System & other" is whatever is used beyond them.
struct CleanerStorage: Equatable, Sendable {
  var total: Int64
  var available: Int64
  /// Apps in /Applications and ~/Applications. nil until measured.
  var apps: Int64?
  /// The caches the clean button offers to clear. nil until measured.
  var caches: Int64?

  var used: Int64 { max(0, max(0, total) - min(max(0, available), max(0, total))) }

  /// Used space that is neither apps nor caches; nil while either is still being measured.
  var system: Int64? {
    guard let apps, let caches else { return nil }
    return max(0, used - apps - caches)
  }

  /// "927.5 GB", "12 GB", "8.2 KB": decimal units like Finder, at most one decimal, no trailing ".0".
  static func format(_ bytes: Int64, locale: Locale = .current) -> String {
    let units = ["KB", "MB", "GB", "TB", "PB"]
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = 1
    formatter.roundingMode = .halfUp
    guard bytes >= 1000 else { return "\(max(0, bytes)) bytes" }
    var value = Double(bytes) / 1000
    var unit = 0
    // Move up a unit when the value would round to 1000 or more ("999.96 GB" reads "1 TB").
    while unit < units.count - 1, (value * 10).rounded() / 10 >= 1000 {
      value /= 1000
      unit += 1
    }
    let number = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
    return "\(number) \(units[unit])"
  }
}

/// The kind of one column in the dotted storage bar.
enum StorageCell: Hashable, Sendable { case apps, caches, system, free }

/// The dotted bar: a grid of `rows` dots by N columns; each column is one kind.
enum CleanerStorageBar {
  static let rows = 6

  /// Columns in order apps, caches, system, free. Used and free space are proportional to the
  /// volume; any category (and any free space) that is not zero keeps at least one column, so a
  /// few kilobytes of caches still show. Categories never take free columns.
  static func columns(_ storage: CleanerStorage, count: Int) -> [StorageCell] {
    guard count > 0 else { return [] }
    let total = max(0, storage.total)
    guard total > 0 else { return Array(repeating: .free, count: count) }
    let used = storage.used
    let free = total - used
    var usedColumns = Int((Double(used) / Double(total) * Double(count)).rounded())
    usedColumns = min(max(usedColumns, used > 0 ? 1 : 0), count)
    if free > 0, usedColumns == count, count > 1 { usedColumns = count - 1 }
    func share(_ bytes: Int64?) -> Int {
      guard let bytes, bytes > 0 else { return 0 }
      return max(1, Int((Double(bytes) / Double(total) * Double(count)).rounded()))
    }
    let apps = min(share(storage.apps), usedColumns)
    let caches = min(share(storage.caches), usedColumns - apps)
    let system = usedColumns - apps - caches
    return Array(repeating: .apps, count: apps) + Array(repeating: .caches, count: caches)
      + Array(repeating: .system, count: system) + Array(repeating: .free, count: count - usedColumns)
  }

  /// A fixed shade per dot (0.3...1), so the bar twinkles the same way on every draw.
  static func brightness(column: Int, row: Int) -> Double {
    var x = UInt64(truncatingIfNeeded: column &* 73_856_093 ^ row &* 19_349_663) &+ 0x9E37_79B9_7F4A_7C15
    x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
    x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
    x ^= x >> 31
    let unit = Double(x % 1000) / 999
    // Two thirds of the dots are bright, the rest dim, as on the reference.
    return unit < 0.36 ? 0.3 + unit * 0.5 : 0.72 + (unit - 0.36) / 0.64 * 0.28
  }
}

/// Where the overview's numbers come from. `live` reads the startup volume, Spotlight's size of
/// each app bundle (falling back to walking the bundle) and the cache folders the clean list shows.
struct CleanerStorageSource: Sendable {
  var volume: @Sendable () -> (total: Int64, available: Int64)?
  var appsBytes: @Sendable ([URL]) -> Int64
  var cachesBytes: @Sendable (URL) -> Int64

  static let live = CleanerStorageSource(
    volume: {
      guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
        .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
      ]), let total = values.volumeTotalCapacity else { return nil }
      return (Int64(total), values.volumeAvailableCapacityForImportantUsage ?? 0)
    },
    appsBytes: { urls in urls.reduce(Int64(0)) { $0 + CleanerStorageSource.bundleBytes($1) } },
    cachesBytes: { home in
      CleanerMatcher.cacheFolders(home: home).reduce(Int64(0)) { $0 + CleanerScanner.size(of: $1) }
    })

  /// Spotlight already knows a bundle's size; walking every file of every app takes many seconds.
  static func bundleBytes(_ url: URL) -> Int64 {
    if let item = MDItemCreateWithURL(nil, url as CFURL),
       let size = MDItemCopyAttribute(item, "kMDItemPhysicalSize" as CFString) as? NSNumber, size.int64Value > 0
    {
      return size.int64Value
    }
    return CleanerScanner.size(of: url)
  }
}

/// The last full measurement, kept between openings of the widget so the numbers show at once.
@MainActor
final class CleanerStorageCache {
  static let shared = CleanerStorageCache()
  /// How long a measurement of apps and caches is shown without measuring again.
  static let maxAge: TimeInterval = 10 * 60
  private(set) var storage: CleanerStorage?
  private var measuredAt: Date?

  func store(_ storage: CleanerStorage, at date: Date = .now) {
    self.storage = storage
    measuredAt = date
  }

  func fresh(now: Date = .now) -> CleanerStorage? {
    guard let measuredAt, now.timeIntervalSince(measuredAt) < Self.maxAge else { return nil }
    return storage
  }
}

/// Whether a dropped file can go into the uninstall review.
enum CleanerDrop {
  enum Reason: Equatable, Sendable {
    case notAnApp, protected, outsideApplications

    var message: String {
      switch self {
      case .notAnApp: L10n.tr("That isn't an app. Drop an app from Applications.")
      case .protected: L10n.tr("Apple's apps and Brim can't be removed.")
      case .outsideApplications: L10n.tr("Only apps in Applications can be removed.")
      }
    }
  }

  enum Outcome: Equatable, Sendable {
    case accept(InstalledApp)
    case reject(Reason)
  }

  static func resolve(
    _ url: URL, bundleID: String?, home: URL, ownBundleID: String? = Bundle.main.bundleIdentifier
  ) -> Outcome {
    guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return .reject(.notAnApp) }
    if let bundleID, bundleID.hasPrefix("com.apple.") || bundleID == ownBundleID { return .reject(.protected) }
    guard CleanerSafety.isRemovableApp(url, bundleID: bundleID, home: home, ownBundleID: ownBundleID) else {
      return .reject(.outsideApplications)
    }
    return .accept(InstalledApp(name: url.deletingPathExtension().lastPathComponent, url: url, bundleID: bundleID))
  }
}
