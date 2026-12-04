import AppKit

/// Entry point for opening the Cleaner. It lives in the island's Widgets tab; Settings and other
/// callers ask the island to open it.
@MainActor
final class CleanerController {
  static let shared = CleanerController()

  /// Which list the island should open on; nil opens the storage overview. Read once by the view's model.
  private(set) var pendingMode: CleanerModel.Mode?
  /// An app dropped on the island's Uninstall tile, waiting for the Cleaner to open on its leftovers.
  private(set) var pendingApp: URL?

  func show(mode: CleanerModel.Mode? = nil) {
    pendingMode = mode
    NotchShelfController.shared.presentWidget(.cleaner)
  }

  /// The island's Uninstall drop tile: opens the Cleaner on the first dropped app's leftovers review.
  func queueUninstall(_ urls: [URL], present: Bool = true) {
    guard let app = urls.first(where: { IslandDragRouting.carriesApp([$0]) }) else { return }
    pendingApp = app
    if present { NotchShelfController.shared.presentWidget(.cleaner) }
  }

  func consumePendingMode() -> CleanerModel.Mode? {
    defer { pendingMode = nil }
    return pendingMode
  }

  func consumePendingApp() -> URL? {
    defer { pendingApp = nil }
    return pendingApp
  }
}
