import SwiftUI

/// The close in two phases, as in the reference: the open card shrinks past the compact size to a
/// bare pill (the hardware notch's size on a notched display), then regrows to the compact width
/// while the compact content blurs in and the bubbles pinch back off. Both phases use the close
/// spring; the regrow starts when the collapse is nearly done.
extension NotchGeometry {
  /// The bare shell between the two phases of a close: on the pill a capsule about twice as wide as
  /// it is tall (the reference's 64 × 33 px), on a notched display the camera housing itself.
  var bareSize: CGSize {
    let height = collapsedSize.height
    guard isFloating else { return CGSize(width: max(notchWidth, 2 * height), height: height) }
    return CGSize(width: min(collapsedSize.width, (height * 1.94).rounded()), height: height)
  }

  /// What the shell is drawn at: open, the bare pill mid-close, or the compact island.
  func shellSize(expanded: Bool) -> CGSize {
    expanded ? expandedSize : bareClose ? bareSize : collapsedSize
  }
}

extension NotchPresentation {
  /// When the regrow starts after a close begins: the close spring at 97% of its travel.
  static func regrowDelay(speedScale: Double) -> Double {
    let close = NotchMotion.Spring.close
    return (IslandMorphTiming.time(toReach: 0.97, response: close.response, damping: close.damping) ?? 0) * speedScale
  }

  /// When the bubbles pinch back off after the regrow starts: the regrow at 80%, as in the
  /// reference, where they split from the compact pill once it has nearly formed.
  static func bubbleReturnDelay(speedScale: Double) -> Double {
    let close = NotchMotion.Spring.close
    return (IslandMorphTiming.time(toReach: 0.8, response: close.response, damping: close.damping) ?? 0) * speedScale
  }

  /// Call inside the animation that sets `isExpanded`. A close collapses to the bare pill on that
  /// animation, regrows to the compact size, then lets the bubbles back; an open cancels all that
  /// (the open card swallows the bubbles). Reduce Motion closes straight to the compact size.
  func beginExpansionPhase(_ expanded: Bool, animated: Bool,
                           speedScale: Double = AppSettings.shared.shellAnimationSpeed.durationScale) {
    regrow?.cancel()
    regrow = nil
    guard !expanded, animated else {
      if geometry.bareClose { geometry.bareClose = false }
      if bubblesHeld { bubblesHeld = false }
      return
    }
    geometry.bareClose = true
    bubblesHeld = true
    let regrowAt = Self.regrowDelay(speedScale: speedScale)
    let bubblesAt = Self.bubbleReturnDelay(speedScale: speedScale)
    regrow = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(regrowAt))
      guard let self, !Task.isCancelled, !self.isExpanded else { return }
      withAnimation(NotchMotion.expansion(false, reduceMotion: false)) { self.geometry.bareClose = false }
      try? await Task.sleep(for: .seconds(bubblesAt))
      guard !Task.isCancelled, !self.isExpanded else { return }
      self.regrow = nil
      self.bubblesHeld = false
      self.refreshBubbles()
    }
  }
}
