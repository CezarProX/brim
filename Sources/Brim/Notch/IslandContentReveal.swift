import SwiftUI

/// When the open card's content shows. The reference grows the shell empty and blurs the content in
/// over its last few percent; on close the content is gone on the first frame.
///
/// The content itself is mounted at once (so focus, hotkeys and the first layout happen at the start
/// of the open, not mid-morph) but kept at opacity 0 until the open spring reaches
/// `IslandMorphTiming.arrival`, then revealed with a short ease in a transaction of its own. Content
/// hosted in AppKit or drawn in layers of its own (the Home shelf's scroll view) takes its opacity
/// from the transaction it changes in, not frame by frame, so a window on the shell's own progress
/// showed it at once, cropped by the growing shell; its own short ease it does follow.
extension NotchPresentation {
  /// Follows the island opening or closing. Call it before the animated change of `isExpanded`
  /// (the controller does; the view repeats it, which is a no-op once the reveal is set up).
  /// - Parameter animated: false shows the content at once (Reduce Motion, already open on appear).
  func followExpansion(_ open: Bool, animated: Bool,
                       speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale) {
    guard open else {
      hideContent()
      return
    }
    if !contentMounted { contentMounted = true }
    guard !contentRevealed, contentReveal == nil else { return }
    guard animated else {
      contentRevealed = true
      return
    }
    let delay = IslandMorphTiming.arrivalDelay(speedScale: speedScale)
    contentReveal = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard let self, !Task.isCancelled else { return }
      self.contentReveal = nil
      guard self.isExpanded else { return }
      withAnimation(.easeOut(duration: IslandMorphTiming.arrivalFade)) { self.contentRevealed = true }
    }
  }

  /// Takes the open card's content down at once, in a transaction of its own, before a close. Hidden
  /// or removed inside the close's animation, AppKit-hosted content (scroll views, the cards' glass)
  /// ignored the opacity and stayed for that whole spring: a dark slab, or with the glass kept
  /// through the close, a lighter panel inside the shrinking shell. Unmounted here it goes at once.
  func hideContent() {
    contentReveal?.cancel()
    contentReveal = nil
    guard contentRevealed || contentMounted else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      contentRevealed = false
      contentMounted = false
    }
  }
}
