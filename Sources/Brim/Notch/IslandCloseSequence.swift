import SwiftUI

/// The close is one retract on the close spring, straight to the compact island: the open content
/// blurs out over its first third while the shell is already moving, the compact content blurs in
/// over its last third (`IslandMorphTiming.compactArrival`), and the bubbles split back off as the
/// shell lands. (1.1.1 collapsed to a bare pill and regrew from it: two motions, read on a notch as
/// shrink, stop, pop.)
extension NotchGeometry {
  /// What the shell is drawn at: open or the compact island.
  func shellSize(expanded: Bool) -> CGSize {
    expanded ? expandedSize : collapsedSize
  }
}

extension NotchPresentation {
  /// When the bubbles split back off after a close begins: the close spring at the start of the
  /// compact content's arrival, so they come out of the landing pill with its content.
  static func bubbleReturnDelay(speedScale: Double) -> Double {
    let close = NotchMotion.Spring.close
    return (IslandMorphTiming.time(toReach: IslandMorphTiming.compactArrival.lowerBound, response: close.response,
                                   damping: close.damping) ?? 0) * speedScale
  }

  /// Call inside the animation that sets `isExpanded`. A close holds the bubbles back until the
  /// shell has nearly landed; an open cancels that (the open card swallows the bubbles). Reduce
  /// Motion lets them back at once.
  func beginExpansionPhase(_ expanded: Bool, animated: Bool,
                           speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale) {
    bubbleReturn?.cancel()
    bubbleReturn = nil
    guard !expanded, animated else {
      if bubblesHeld { bubblesHeld = false }
      return
    }
    bubblesHeld = true
    let bubblesAt = Self.bubbleReturnDelay(speedScale: speedScale)
    bubbleReturn = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(bubblesAt))
      guard let self, !Task.isCancelled, !self.isExpanded else { return }
      self.bubbleReturn = nil
      self.bubblesHeld = false
      self.refreshBubbles()
    }
  }
}
