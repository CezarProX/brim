import Foundation
import Testing

@testable import Brim

@Suite struct CleanerStorageTests {
  private let gb: Int64 = 1_000_000_000

  // MARK: Totals

  @Test func usedAndSystemComeFromTheVolumeAndTheMeasuredCategories() {
    let storage = CleanerStorage(total: 994_400_000_000, available: 66_900_000_000, apps: 12 * gb, caches: 8_200)
    #expect(storage.used == 927_500_000_000)
    #expect(storage.system == 927_500_000_000 - 12 * gb - 8_200)
  }

  @Test func systemIsUnknownUntilBothCategoriesAreMeasured() {
    #expect(CleanerStorage(total: 100 * gb, available: 40 * gb, apps: nil, caches: 1).system == nil)
    #expect(CleanerStorage(total: 100 * gb, available: 40 * gb, apps: 1, caches: nil).system == nil)
  }

  @Test func garbageVolumeNumbersNeverGoNegative() {
    let odd = CleanerStorage(total: 10 * gb, available: 12 * gb, apps: 3 * gb, caches: 1 * gb)
    #expect(odd.used == 0)
    #expect(odd.system == 0)
    #expect(CleanerStorage(total: -5, available: 0, apps: nil, caches: nil).used == 0)
  }

  // MARK: Bar

  private func counts(_ cells: [StorageCell]) -> [StorageCell: Int] {
    cells.reduce(into: [:]) { $0[$1, default: 0] += 1 }
  }

  @Test func referenceDiskGivesOneColumnEachToAppsAndCachesAndAProportionalFreeTail() {
    let storage = CleanerStorage(total: 994_400_000_000, available: 66_900_000_000, apps: 12 * gb, caches: 8_200)
    let cells = CleanerStorageBar.columns(storage, count: 76)
    #expect(cells.count == 76)
    let c = counts(cells)
    #expect(c[.apps] == 1)
    #expect(c[.caches] == 1, "a few kilobytes still earn a visible column")
    #expect(c[.free] == 5)  // 6.7% of 76 = 5.1
    #expect(c[.system] == 69)
    #expect(Array(cells.prefix(3)) == [.apps, .caches, .system])
    #expect(cells.last == .free)
  }

  @Test func columnsAreOrderedAppsCachesSystemFree() {
    let storage = CleanerStorage(total: 100 * gb, available: 50 * gb, apps: 20 * gb, caches: 10 * gb)
    let cells = CleanerStorageBar.columns(storage, count: 10)
    #expect(cells == [.apps, .apps, .caches, .system, .system, .free, .free, .free, .free, .free])
  }

  @Test func unmeasuredCategoriesShowAsSystemUntilTheyArrive() {
    let storage = CleanerStorage(total: 100 * gb, available: 50 * gb, apps: nil, caches: nil)
    let c = counts(CleanerStorageBar.columns(storage, count: 10))
    #expect(c[.system] == 5 && c[.free] == 5 && c[.apps] == nil && c[.caches] == nil)
  }

  @Test func zeroCategoriesGetNoColumn() {
    let storage = CleanerStorage(total: 100 * gb, available: 50 * gb, apps: 0, caches: 0)
    let c = counts(CleanerStorageBar.columns(storage, count: 10))
    #expect(c[.apps] == nil && c[.caches] == nil && c[.system] == 5)
  }

  @Test func fullAndEmptyDisks() {
    let full = CleanerStorage(total: 100 * gb, available: 0, apps: 10 * gb, caches: 0)
    #expect(!CleanerStorageBar.columns(full, count: 20).contains(.free))
    let nearlyFull = CleanerStorage(total: 100 * gb, available: 100_000, apps: 10 * gb, caches: 0)
    #expect(CleanerStorageBar.columns(nearlyFull, count: 20).last == .free, "any free space keeps one column")
    let empty = CleanerStorage(total: 100 * gb, available: 100 * gb, apps: 0, caches: 0)
    #expect(CleanerStorageBar.columns(empty, count: 20) == Array(repeating: .free, count: 20))
    let unknown = CleanerStorage(total: 0, available: 0, apps: nil, caches: nil)
    #expect(CleanerStorageBar.columns(unknown, count: 8) == Array(repeating: .free, count: 8))
    #expect(CleanerStorageBar.columns(full, count: 0).isEmpty)
  }

  @Test func categoriesNeverSpillIntoFreeSpace() {
    // Measured apps larger than what the volume says is used (APFS clones, purgeable space).
    let storage = CleanerStorage(total: 100 * gb, available: 90 * gb, apps: 30 * gb, caches: 5 * gb)
    let cells = CleanerStorageBar.columns(storage, count: 10)
    #expect(cells.count == 10)
    #expect(counts(cells)[.free] == 9)
  }

  @Test func columnCountAlwaysMatches() {
    for count in [1, 2, 3, 7, 40, 76, 120] {
      for available in [0, 1, 30 * gb, 99 * gb, 100 * gb] as [Int64] {
        let s = CleanerStorage(total: 100 * gb, available: available, apps: 3 * gb, caches: 1)
        #expect(CleanerStorageBar.columns(s, count: count).count == count)
      }
    }
  }

  @Test func cellBrightnessIsStableAndInRange() {
    for column in 0..<40 {
      for row in 0..<CleanerStorageBar.rows {
        let value = CleanerStorageBar.brightness(column: column, row: row)
        #expect(value >= 0.3 && value <= 1)
        #expect(value == CleanerStorageBar.brightness(column: column, row: row))
      }
    }
    let values = Set((0..<60).map { CleanerStorageBar.brightness(column: $0, row: 2) })
    #expect(values.count > 2, "the dots twinkle, they are not all one shade")
  }

  // MARK: Formatting

  @Test func formatsLikeTheReference() {
    let en = Locale(identifier: "en_US")
    #expect(CleanerStorage.format(927_500_000_000, locale: en) == "927.5 GB")
    #expect(CleanerStorage.format(994_449_000_000, locale: en) == "994.4 GB")
    #expect(CleanerStorage.format(12_000_000_000, locale: en) == "12 GB")
    #expect(CleanerStorage.format(12_040_000_000, locale: en) == "12 GB")
    #expect(CleanerStorage.format(8_200, locale: en) == "8.2 KB")
    #expect(CleanerStorage.format(999, locale: en) == "999 bytes")
    #expect(CleanerStorage.format(0, locale: en) == "0 bytes")
    #expect(CleanerStorage.format(1_310_000_000, locale: en) == "1.3 GB")
    #expect(CleanerStorage.format(2_000_000_000_000, locale: en) == "2 TB")
  }

  @Test func roundingUpCarriesIntoTheNextUnit() {
    let en = Locale(identifier: "en_US")
    #expect(CleanerStorage.format(999_960_000_000, locale: en) == "1 TB")
    #expect(CleanerStorage.format(999_960, locale: en) == "1 MB")
  }

  @Test func romanianUsesADecimalComma() {
    #expect(CleanerStorage.format(927_500_000_000, locale: Locale(identifier: "ro_RO")) == "927,5 GB")
    #expect(CleanerStorage.format(-4, locale: Locale(identifier: "ro_RO")) == "0 bytes")
  }

  // MARK: Live source (smoke)

  @Test func liveSourceReadsThisMac() throws {
    let volume = try #require(CleanerStorageSource.live.volume())
    #expect(volume.total > 0 && volume.available >= 0 && volume.available <= volume.total)
    let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
    if FileManager.default.fileExists(atPath: calculator.path) {
      #expect(CleanerStorageSource.bundleBytes(calculator) > 100_000)
    }
  }

  // MARK: Dropping an app

  @Test func dropAcceptsOnlyRemovableApps() {
    let home = URL(fileURLWithPath: "/Users/someone")
    let url = URL(fileURLWithPath: "/Applications/Slack.app")
    let slack = CleanerDrop.resolve(url, bundleID: "com.tinyspeck.slack", home: home, ownBundleID: "brim")
    #expect(slack == .accept(InstalledApp(name: "Slack", url: url, bundleID: "com.tinyspeck.slack")))
    let mine = CleanerDrop.resolve(home.appendingPathComponent("Applications/Tool.app"), bundleID: nil, home: home, ownBundleID: "brim")
    if case .accept = mine {} else { Issue.record("an app in ~/Applications is removable") }
  }

  @Test func dropRefusesWithAReason() {
    let home = URL(fileURLWithPath: "/Users/someone")
    let resolve = { (path: String, id: String?) in
      CleanerDrop.resolve(URL(fileURLWithPath: path), bundleID: id, home: home, ownBundleID: "com.brim.app")
    }
    #expect(resolve("/Users/someone/Desktop/notes.txt", nil) == .reject(.notAnApp))
    #expect(resolve("/Applications/Safari.app", "com.apple.Safari") == .reject(.protected))
    #expect(resolve("/Applications/Brim.app", "com.brim.app") == .reject(.protected))
    #expect(resolve("/Users/someone/Downloads/Thing.app", "com.thing") == .reject(.outsideApplications))
    #expect(resolve("/System/Applications/Chess.app", "org.chess") == .reject(.outsideApplications))
    for reason in [CleanerDrop.Reason.notAnApp, .protected, .outsideApplications] { #expect(!reason.message.isEmpty) }
  }
}

// MARK: - Model

@MainActor
@Suite(.serialized)
struct CleanerOverviewModelTests {
  private func fixture() throws -> (root: URL, model: CleanerModel, cache: CleanerStorageCache) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleaner-overview-\(UUID().uuidString)")
    let app = root.appendingPathComponent("Applications/Slack.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let source = CleanerStorageSource(
      volume: { (total: 500_000_000_000, available: 100_000_000_000) },
      appsBytes: { urls in Int64(urls.count) * 1_000_000_000 },
      cachesBytes: { _ in 42_000 })
    let cache = CleanerStorageCache()
    let installed = [InstalledApp(name: "Slack", url: app, bundleID: "com.example.Slack")]
    let model = CleanerModel(home: root, apps: installed, trasher: { _ in }, storageSource: source, storageCache: cache)
    return (root, model, cache)
  }

  private func settle(_ model: CleanerModel) async throws {
    for _ in 0..<150 where model.isMeasuring || model.isScanning { try await Task.sleep(for: .milliseconds(20)) }
  }

  @Test func opensOnTheOverviewAndMeasuresRealNumbers() async throws {
    let f = try fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    #expect(f.model.showsOverview)
    f.model.measureStorage()
    #expect(f.model.storage?.total == 500_000_000_000, "volume numbers are immediate")
    try await settle(f.model)
    #expect(f.model.storage?.apps == 1_000_000_000)
    #expect(f.model.storage?.caches == 42_000)
    #expect(f.cache.storage?.apps == 1_000_000_000, "kept for the next time the widget opens")
  }

  @Test func aFreshCacheIsShownWithoutRemeasuring() async throws {
    let f = try fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    f.cache.store(CleanerStorage(total: 1, available: 0, apps: 7, caches: 9), at: .now)
    f.model.measureStorage()
    #expect(f.model.storage?.apps == 7 && f.model.storage?.caches == 9)
    #expect(f.model.storage?.total == 500_000_000_000, "the volume is always read fresh")
    #expect(!f.model.isMeasuring)
    f.model.measureStorage(force: true)
    try await settle(f.model)
    #expect(f.model.storage?.apps == 1_000_000_000)
  }

  @Test func listsOpenFromTheOverviewAndComeBack() async throws {
    let f = try fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    f.model.openList(.caches)
    #expect(!f.model.showsOverview && f.model.mode == .caches)
    try await settle(f.model)
    f.model.showOverview()
    #expect(f.model.showsOverview && f.model.selected.isEmpty && !f.model.confirming)
    f.model.openList(.uninstall)
    #expect(!f.model.showsOverview && f.model.mode == .uninstall)
  }

  @Test func droppingAnAppOpensItsReviewWithNothingTicked() async throws {
    let f = try fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let url = f.root.appendingPathComponent("Applications/Slack.app")
    #expect(f.model.drop(url))
    #expect(f.model.chosen?.url == url)
    try await settle(f.model)
    #expect(f.model.selected.isEmpty && !f.model.includeApp, "a drop never ticks anything")
    f.model.leaveApp()
    #expect(f.model.showsOverview, "back from a dropped app returns to the overview")
  }

  @Test func droppingSomethingElseExplainsWhy() throws {
    let f = try fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    #expect(!f.model.drop(URL(fileURLWithPath: "/Applications/Safari.app")))
    #expect(f.model.chosen == nil)
    #expect(!f.model.drop(f.root.appendingPathComponent("notes.txt")))
    #expect(f.model.message == CleanerDrop.Reason.notAnApp.message)
  }
}
