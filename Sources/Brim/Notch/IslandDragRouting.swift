import AppKit
import UniformTypeIdentifiers

extension IslandWidgetTile {
  /// Widgets with a drop target of their own: a file they can take, dragged to the island, goes to
  /// them rather than to the quick-action tiles.
  var acceptsFileDrops: Bool { self == .cleaner || self == .removeBackground }

  /// Whether this widget's drop target takes these files: an app for the Cleaner, an image for
  /// Remove Background.
  func takesDrop(of urls: [URL]) -> Bool {
    switch self {
    case .cleaner: IslandDragRouting.carriesApp(urls)
    case .removeBackground: urls.contains { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    default: false
    }
  }
}

/// Where a file dragged toward the island goes.
enum IslandDragRouting {
  enum Route: Equatable {
    /// The open (or remembered) widget keeps the island and takes the drop.
    case widget
    /// The quick-action tiles; `uninstall` adds a tile that hands an app to the Cleaner.
    case tiles(uninstall: Bool)
  }

  /// - Parameters:
  ///   - open: the island is open now.
  ///   - openWidget: the widget open on it.
  ///   - remembered: the widget it closed on; reopening restores it, so a drop widget the user left
  ///     to fetch a file from Finder is reopened instead of being replaced by the tiles.
  ///   - dragged: the files in the drag; a widget keeps only a drag it can take.
  static func route(open: Bool, openWidget: IslandWidgetTile?, remembered: IslandWidgetTile?, dragged: [URL]) -> Route {
    let widget = open ? openWidget : remembered
    if let widget, widget.acceptsFileDrops, widget.takesDrop(of: dragged) { return .widget }
    return .tiles(uninstall: carriesApp(dragged))
  }

  static func carriesApp(_ urls: [URL]) -> Bool {
    urls.contains { $0.pathExtension.lowercased() == "app" }
  }

  /// The drag pasteboard read once per drag (per change count): the hover tick asks every frame.
  @MainActor private static var cached: (change: Int, urls: [URL])?

  /// The file URLs on the drag pasteboard right now (empty when nothing readable is being dragged).
  @MainActor static func draggedURLs() -> [URL] {
    let board = NSPasteboard(name: .drag)
    let change = board.changeCount
    if let cached, cached.change == change { return cached.urls }
    let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    cached = (change, urls)
    return urls
  }
}
