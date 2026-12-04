import AppKit

extension IslandWidgetTile {
  /// Widgets with a drop target of their own: a file dragged to the island goes to them, not to the
  /// quick-action tiles.
  var acceptsFileDrops: Bool { self == .cleaner || self == .removeBackground }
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
  static func route(open: Bool, openWidget: IslandWidgetTile?, remembered: IslandWidgetTile?, dragged: [URL]) -> Route {
    let widget = open ? openWidget : remembered
    if widget?.acceptsFileDrops == true { return .widget }
    return .tiles(uninstall: carriesApp(dragged))
  }

  static func carriesApp(_ urls: [URL]) -> Bool {
    urls.contains { $0.pathExtension.lowercased() == "app" }
  }

  /// The file URLs on the drag pasteboard right now (empty when nothing readable is being dragged).
  static func draggedURLs() -> [URL] {
    NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
      as? [URL] ?? []
  }
}
