import SwiftUI

/// When the open card's content shows. The reference grows the shell empty and blurs the content in
/// over its last few percent; on close the content blurs out over the close's first third.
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
      hideContent(animated: animated, speedScale: speedScale)
      return
    }
    // Reopened while the content was still blurring out: it stays mounted and is revealed again.
    contentUnmount?.cancel()
    contentUnmount = nil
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

  /// Takes the open card's content down as a close starts. Animated, it blurs and fades out over
  /// `IslandMorphTiming.departureFade` in a short ease of its own (AppKit-hosted content follows its
  /// own ease, where it ignored a window on the close spring and stayed as a slab), attached to the
  /// shell that is already shrinking, then unmounts. Otherwise, or if it never showed, it goes at once.
  /// Repeated while the fade runs (the view's onChange does), it leaves the fade alone.
  func hideContent(animated: Bool = false,
                   speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale) {
    contentReveal?.cancel()
    contentReveal = nil
    pageReveal?.cancel()
    pageReveal = nil
    guard contentUnmount == nil else { return }
    guard contentRevealed || contentMounted || pageHidden else { return }
    guard animated, contentMounted, contentRevealed, !pageHidden else {
      unmountContent()
      return
    }
    let fade = IslandMorphTiming.departureFade * speedScale
    withAnimation(.easeOut(duration: fade)) { contentRevealed = false }
    contentUnmount = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(fade))
      guard let self, !Task.isCancelled else { return }
      self.contentUnmount = nil
      guard !self.isExpanded else { return }
      self.unmountContent()
    }
  }

  private func unmountContent() {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      contentRevealed = false
      contentMounted = false
      pageHidden = false
    }
  }

  /// The open island changed what it shows (another page, widget or activity card): the content
  /// hides at once and is revealed when the layout spring that resizes the shell reaches the arrival
  /// window. Pages built on scroll views or animated drawings (Clipboard, Tray, the Home shelf, the
  /// waveforms) take their opacity from the transaction they change in, so a window on that spring's
  /// progress showed them at once, cropped by the shell still resizing.
  func followPageChange(reduceMotion: Bool,
                        speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale) {
    guard isExpanded, contentMounted, !reduceMotion else { return }
    pageReveal?.cancel()
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { pageHidden = true }
    let delay = IslandMorphTiming.pageArrivalDelay(speedScale: speedScale)
    pageReveal = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard let self, !Task.isCancelled else { return }
      self.pageReveal = nil
      withAnimation(.easeOut(duration: IslandMorphTiming.pageArrivalFade * speedScale)) { self.pageHidden = false }
    }
  }
}
