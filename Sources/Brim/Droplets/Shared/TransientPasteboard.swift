import AppKit

/// Brim's short-lived pasteboard writes around a synthetic paste or copy (emoji, snippets,
/// reading a selection), and putting the user's clipboard back afterwards. The temporary item
/// is marked transient (Brim's own marker too, so its history skips it whatever the privacy
/// settings), and the restored clipboard is marked restored, so neither lands in history again.
enum TransientPasteboard {
  static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
  static let restoredType = NSPasteboard.PasteboardType("org.nspasteboard.RestoredType")
  /// The marker ClipboardStore puts on its own writes; the history never records it.
  static let ownType = NSPasteboard.PasteboardType("io.github.cezarprox.brim.clipboard-replay")

  struct Snapshot { let items: [[NSPasteboard.PasteboardType: Data]] }

  /// The user's clipboard behind a temporary item that is still on the pasteboard, waiting to be
  /// put back. A second paste that starts meanwhile saves that, not the first temporary item.
  @MainActor private static var pending: (board: NSPasteboard.Name, changeCount: Int, saved: Snapshot)?

  @MainActor
  static func snapshot(_ pasteboard: NSPasteboard) -> Snapshot {
    if let pending, pending.board == pasteboard.name, pending.changeCount == pasteboard.changeCount {
      return pending.saved
    }
    return Snapshot(
      items: (pasteboard.pasteboardItems ?? []).map { item in
        Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
      })
  }

  /// Puts `text` on the pasteboard for a moment; returns the change count it got. `saved` is the
  /// clipboard it will put back, remembered until then for a paste that starts in between.
  @MainActor @discardableResult
  static func writeTemporary(_ text: String, to pasteboard: NSPasteboard, saving saved: Snapshot? = nil) -> Int {
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    item.setData(Data(), forType: transientType)
    item.setData(Data(), forType: ownType)
    pasteboard.clearContents()
    pasteboard.writeObjects([item])
    pending = saved.map { (pasteboard.name, pasteboard.changeCount, $0) }
    return pasteboard.changeCount
  }

  /// Puts the saved clipboard back, unless something else was copied since the change count
  /// `expected` (then the user's newer copy wins). Returns whether it restored.
  @MainActor @discardableResult
  static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard, ifUnchangedSince expected: Int) -> Bool {
    guard pasteboard.changeCount == expected else { return false }
    if pending?.board == pasteboard.name { pending = nil }
    pasteboard.clearContents()
    let restored = snapshot.items.map { entry -> NSPasteboardItem in
      let item = NSPasteboardItem()
      entry.forEach { item.setData($1, forType: $0) }
      item.setData(Data(), forType: restoredType)
      return item
    }
    if !restored.isEmpty { pasteboard.writeObjects(restored) }
    return true
  }
}
