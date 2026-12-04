import SwiftUI

/// Opening and closing the island, as the controller and the film harness both do it. The shell,
/// its glass and its content move on the transition engine (`IslandStage`), which follows
/// `isExpanded` through `NotchShelfView`'s target; what is left here is the state change and the
/// bubbles, which still ride the expansion spring and are held back while a close plays out.
extension NotchGeometry {
  /// What the shell is drawn at: open or the compact island.
  func shellSize(expanded: Bool) -> CGSize {
    expanded ? expandedSize : collapsedSize
  }
}

extension NotchPresentation {
  /// Opens or closes the island: the one call the controller (`setExpanded`) and the film harness
  /// make. `completion` runs once the change's animations are done.
  func applyExpanded(_ expanded: Bool, reduceMotion: Bool, completion: (@MainActor () -> Void)? = nil) {
    withAnimation(NotchMotion.expansion(expanded, reduceMotion: reduceMotion), completionCriteria: .removed) {
      isExpanded = expanded
      beginExpansionPhase(expanded, animated: !reduceMotion)
      refreshBubbles()
    } completion: {
      completion?()
    }
  }

  /// When the bubbles split back off after a close begins: the close spring where the compact
  /// content starts to arrive, so they come out of the landing pill with it.
  static func bubbleReturnDelay(speedScale: Double) -> Double {
    let close = NotchMotion.Spring.close
    return (IslandMorphTiming.time(toReach: IslandTimeline.windows(.close).incoming.lowerBound,
                                   response: close.response, damping: close.damping) ?? 0) * speedScale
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
