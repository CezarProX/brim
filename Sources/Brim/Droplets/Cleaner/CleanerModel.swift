import AppKit
import SwiftUI

struct CleanerItem: Identifiable, Hashable {
  let leftover: Leftover
  var size: Int64
  var id: String { leftover.id }
}

/// State for the Cleaner: the app list, the chosen app's leftovers, the cache view.
///
/// Safety rules, all enforced here and in `CleanerSafety`:
/// - nothing is ticked until you tick it (or press "Select suggested", which only ticks files named
///   after the app's bundle identifier),
/// - nothing moves until a second, explicit confirmation that states the count and size,
/// - everything goes to the Trash; nothing is deleted outright.
@MainActor
final class CleanerModel: ObservableObject {
  enum Mode: String, CaseIterable, Identifiable {
    case uninstall = "Uninstall", caches = "Caches"
    var id: String { rawValue }
    var title: String { self == .uninstall ? L10n.tr("Apps") : L10n.tr("Caches") }
  }

  @Published var mode: Mode = .uninstall
  @Published var search = ""
  @Published private(set) var apps: [InstalledApp] = []
  @Published private(set) var appsLoaded = false
  @Published private(set) var chosen: InstalledApp?
  @Published private(set) var items: [CleanerItem] = []
  @Published private(set) var appSize: Int64 = 0
  @Published private(set) var cacheItems: [CleanerItem] = []
  @Published private(set) var cachesLoaded = false
  @Published private(set) var selected: Set<String> = []
  @Published private(set) var includeApp = false
  @Published private(set) var isScanning = false
  @Published private(set) var confirming = false
  @Published private(set) var message: String?
  /// The storage overview is the first screen; the app list and the cache list open from it.
  @Published private(set) var showsOverview = true
  /// Volume size and free space, plus the measured categories once they arrive.
  @Published private(set) var storage: CleanerStorage?
  @Published private(set) var isMeasuring = false
  /// Why the last dropped file was refused; cleared by the next action.
  @Published private(set) var dropRefusal: CleanerDrop.Reason?

  let home: URL
  private let trasher: (URL) throws -> Void
  private let storageSource: CleanerStorageSource
  private let storageCache: CleanerStorageCache
  private var scanTask: Task<Void, Never>?
  private var measureTask: Task<Void, Never>?
  /// `isRunning` is read live, so redraw when any app launches or quits (quitting the chosen
  /// app unblocks "Move to Trash" right away).
  private let appWatcher = CleanerAppWatcher()

  init(
    home: URL = FileManager.default.homeDirectoryForCurrentUser, apps: [InstalledApp]? = nil,
    trasher: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
    storageSource: CleanerStorageSource = .live, storageCache: CleanerStorageCache? = nil
  ) {
    self.home = home
    self.trasher = trasher
    self.storageSource = storageSource
    self.storageCache = storageCache ?? .shared
    appWatcher.onChange = { [weak self] in self?.objectWillChange.send() }
    if let apps {
      self.apps = apps
      appsLoaded = true
    } else {
      Task { await self.loadApps() }
    }
  }

  var filteredApps: [InstalledApp] {
    let removable = apps.filter { CleanerSafety.isRemovableApp($0.url, bundleID: $0.bundleID, home: home) }
    let query = search.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return removable }
    return removable.filter { $0.name.localizedCaseInsensitiveContains(query) }
  }

  var isRunning: Bool {
    guard let id = chosen?.bundleID else { return false }
    return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
  }

  private var currentItems: [CleanerItem] { mode == .uninstall ? items : cacheItems }
  private var appCounts: Bool { mode == .uninstall && includeApp && chosen != nil }

  var selectedBytes: Int64 {
    currentItems.filter { selected.contains($0.id) }.reduce(Int64(0)) { $0 + $1.size } + (appCounts ? appSize : 0)
  }

  var selectionCount: Int { selected.count + (appCounts ? 1 : 0) }

  /// Items whose name carries the app's bundle identifier: the ones "Select suggested" ticks.
  var suggestedIDs: Set<String> {
    Set(currentItems.filter { $0.leftover.confidence == .bundleID }.map(\.id))
  }

  /// True when the app is open and the app itself is ticked: it cannot be trashed while running.
  var blockedByRunningApp: Bool { appCounts && isRunning }

  var canMove: Bool { selectionCount > 0 && !blockedByRunningApp && !isScanning }

  /// Opens on the right screen: the overview measures storage, the app list loads itself, the
  /// cache list loads when first shown.
  func refreshIfNeeded() {
    if storage == nil { measureStorage() }
    if !showsOverview, mode == .caches, !cachesLoaded, !isScanning { loadCaches() }
  }

  func loadApps() async {
    // Always a fresh scan: Cleaner must not list an app that was already removed.
    apps = await InstalledApps.shared.all(forceRefresh: true)
    appsLoaded = true
  }

  func choose(_ app: InstalledApp) {
    chosen = app
    items = []
    selected = []
    confirming = false
    message = nil
    includeApp = false
    scanTask?.cancel()
    isScanning = true
    let home = self.home
    let others = Set(apps.filter { $0.url != app.url }.compactMap(\.bundleID))
    scanTask = Task {
      let (found, appBytes) = await Task.detached(priority: .userInitiated) {
        let leftovers = CleanerMatcher.find(appName: app.name, bundleID: app.bundleID, home: home, otherBundleIDs: others)
        let sized = leftovers.map { CleanerItem(leftover: $0, size: CleanerScanner.size(of: $0.url)) }
        return (sized, CleanerScanner.size(of: app.url))
      }.value
      guard !Task.isCancelled else { return }
      items = found.sorted { $0.size > $1.size }
      appSize = appBytes
      isScanning = false
    }
  }

  /// Back to the app list (or to the overview, when the app came from a drop there).
  func leaveApp() {
    scanTask?.cancel()
    chosen = nil
    items = []
    selected = []
    includeApp = false
    confirming = false
    isScanning = false
  }

  // MARK: Overview

  /// Opens the app list or the cache list on top of the overview.
  func openList(_ list: Mode) {
    message = nil
    dropRefusal = nil
    showsOverview = false
    if list != mode {
      switchMode(list)
    } else if list == .caches, !cachesLoaded, !isScanning {
      loadCaches()
    }
  }

  func showOverview() {
    leaveApp()
    selected = []
    confirming = false
    showsOverview = true
  }

  /// An app dropped on the widget opens its review: the same unticked list as picking it from the
  /// app list. Anything that may not be removed is refused with a reason. True when accepted.
  @discardableResult
  func drop(_ url: URL) -> Bool {
    let bundleID = apps.first { $0.url.standardizedFileURL == url.standardizedFileURL }?.bundleID
      ?? Bundle(url: url)?.bundleIdentifier
    switch CleanerDrop.resolve(url, bundleID: bundleID, home: home) {
    case .accept(let app):
      dropRefusal = nil
      choose(app)
      return true
    case .reject(let reason):
      dropRefusal = reason
      message = reason.message
      return false
    }
  }

  /// Reads the volume now; measures apps and caches in the background unless a recent measurement
  /// is cached (`force` always measures again).
  func measureStorage(force: Bool = false) {
    let source = storageSource
    guard let volume = source.volume() else { return }
    let cached = force ? nil : storageCache.fresh()
    storage = CleanerStorage(total: volume.total, available: volume.available, apps: cached?.apps, caches: cached?.caches)
    guard cached == nil else { return }
    measureTask?.cancel()
    isMeasuring = true
    let home = self.home
    measureTask = Task {
      if !appsLoaded { await loadApps() }
      let urls = apps.map(\.url).filter { !$0.standardizedFileURL.path.hasPrefix("/System/") }
      async let appBytes = Task.detached(priority: .utility) { source.appsBytes(urls) }.value
      async let cacheBytes = Task.detached(priority: .utility) { source.cachesBytes(home) }.value
      let (apps, caches) = await (appBytes, cacheBytes)
      guard !Task.isCancelled else { return }
      let fresh = source.volume() ?? volume
      let measured = CleanerStorage(total: fresh.total, available: fresh.available, apps: apps, caches: caches)
      storage = measured
      storageCache.store(measured)
      isMeasuring = false
    }
  }

  func switchMode(_ new: Mode) {
    guard new != mode else { return }
    mode = new
    selected = []
    confirming = false
    message = nil
    if new == .caches, !cachesLoaded { loadCaches() }
  }

  func loadCaches() {
    isScanning = true
    selected = []
    confirming = false
    let home = self.home
    Task {
      let sized = await Task.detached(priority: .userInitiated) {
        CleanerMatcher.cacheFolders(home: home).map {
          CleanerItem(leftover: Leftover(url: $0, category: "Caches", confidence: .bundleID), size: CleanerScanner.size(of: $0))
        }
      }.value
      cacheItems = sized.sorted { $0.size > $1.size }
      cachesLoaded = true
      isScanning = false
    }
  }

  func toggle(_ item: CleanerItem) {
    if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    confirming = false
  }

  func toggleApp() {
    includeApp.toggle()
    confirming = false
  }

  func selectSuggested() {
    selected = suggestedIDs
    confirming = false
  }

  func selectAll() {
    selected = Set(currentItems.map(\.id))
    confirming = false
  }

  func clearSelection() {
    selected = []
    includeApp = false
    confirming = false
  }

  func reveal(_ item: CleanerItem) {
    NSWorkspace.shared.activateFileViewerSelecting([item.leftover.url])
  }

  // MARK: Moving to the Trash (two steps)

  /// Step one: ask for confirmation. Nothing moves.
  func requestMove() {
    guard canMove else { return }
    message = nil
    confirming = true
  }

  func cancelMove() { confirming = false }

  /// Step two: only does anything after `requestMove()`. Moves the ticked items (and the app, if
  /// ticked) to the Trash.
  func confirmMove() {
    guard confirming, canMove else { return }
    confirming = false
    let list = currentItems
    var urls = list.filter { selected.contains($0.id) }.map(\.leftover.url)
    var sizes = Dictionary(list.map { ($0.leftover.url, $0.size) }, uniquingKeysWith: { first, _ in first })
    if appCounts, let app = chosen {
      urls.insert(app.url, at: 0)
      sizes[app.url] = appSize
    }
    let home = self.home
    let bundleID = chosen?.bundleID
    let appURL = chosen?.url
    let outcome = CleanerScanner.trash(urls, sizes: sizes, trasher: trasher) { url in
      if url == appURL { return CleanerSafety.isRemovableApp(url, bundleID: bundleID, home: home) }
      return CleanerSafety.isSafeLeftover(url, home: home)
    }
    let ok = outcome.moved.count
    let freed = CleanerScanner.format(outcome.freed)
    if outcome.failed.isEmpty {
      message = L10n.tr("Moved %lld to the Trash (%@).", ok, freed)
    } else {
      message = L10n.tr("Moved %lld; %lld could not be moved: %@", ok, outcome.failed.count, outcome.failed[0].1)
    }
    let movedPaths = Set(outcome.moved.map(\.path))
    items.removeAll { movedPaths.contains($0.leftover.url.path) }
    cacheItems.removeAll { movedPaths.contains($0.leftover.url.path) }
    selected.subtract(movedPaths)
    if let appURL, movedPaths.contains(appURL.path) {
      apps.removeAll { $0.url == appURL }
      leaveApp()
    } else {
      includeApp = false
    }
    if !outcome.moved.isEmpty, storage != nil { measureStorage(force: true) }
  }
}

/// Calls `onChange` on the main thread whenever an app launches or quits.
private final class CleanerAppWatcher {
  var onChange: @MainActor () -> Void = {}
  private var tokens: [NSObjectProtocol] = []

  init() {
    let center = NSWorkspace.shared.notificationCenter
    tokens = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map {
      center.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.onChange() }
      }
    }
  }

  deinit { tokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver) }
}
