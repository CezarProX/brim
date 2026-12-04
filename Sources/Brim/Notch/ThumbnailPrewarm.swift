import AppKit

/// Reads and decodes thumbnails off the main thread. The Clipboard page read each thumbnail from
/// disk while SwiftUI built it, the first time it was shown: about 110 ms on the main thread in the
/// middle of the page change's resize (the card stopped, then jumped). The stores call this once the
/// island has opened, so the page finds its thumbnails in memory.
enum ThumbnailPrewarm {
  /// A decoded bitmap handed back to the main actor; not touched from two threads at once.
  struct Decoded: @unchecked Sendable {
    let id: UUID
    let rep: NSBitmapImageRep

    @MainActor var image: NSImage {
      let image = NSImage(size: rep.size)
      image.addRepresentation(rep)
      return image
    }
  }

  /// Decodes `files` at background priority and delivers the ones that loaded on the main actor.
  static func load(_ files: [(UUID, URL)], deliver: @escaping @MainActor ([Decoded]) -> Void) {
    guard !files.isEmpty else { return }
    Task.detached(priority: .utility) {
      // NSBitmapImageRep(data:) decodes the PNG now, not at first draw.
      let decoded = files.compactMap { id, url in
        (try? Data(contentsOf: url)).flatMap(NSBitmapImageRep.init(data:)).map { Decoded(id: id, rep: $0) }
      }
      await MainActor.run { deliver(decoded) }
    }
  }
}
