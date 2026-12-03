import AppKit

/// Entry point for opening the Cleaner. It lives in the island's Widgets tab; Settings and other
/// callers ask the island to open it.
@MainActor
final class CleanerController {
  static let shared = CleanerController()

  /// Which list the island should open on; nil opens the storage overview. Read once by the view's model.
  private(set) var pendingMode: CleanerModel.Mode?

  func show(mode: CleanerModel.Mode? = nil) {
    pendingMode = mode
    NotchShelfController.shared.presentWidget(.cleaner)
  }

  func consumePendingMode() -> CleanerModel.Mode? {
    defer { pendingMode = nil }
    return pendingMode
  }
}
