import Foundation
import Testing

@testable import Brim

/// Which content owns the island while it morphs: the bubbles re-placed inside the animation that
/// changes the island, a flick handing the notch to a bubble's activity, the open card's content
/// shown only once the open spring is nearly done and hidden before a close, and the identity that
/// decides when the open content swaps.
@MainActor
struct IslandOwnershipTests {
  private func presentation() -> NotchPresentation {
    let presentation = NotchPresentation()
    // A song on the island, an agent and a timer in the bubbles.
    presentation.updateActivities(
      IslandActivities(recording: false, call: false, music: true, timer: true, additional: [.agent]),
      route: .activity(.music))
    return presentation
  }

  @Test func closedIslandHasTheSongWithAgentAndTimerBeside() {
    let presentation = presentation()
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .timer))
  }

  /// A bubble clicked: its activity is selected and the island opens; the open card swallows the
  /// bubbles (the reference's growing shell overtakes them). Closed again, the song has the island
  /// and the agent and timer are back on their sides.
  @Test func openingSwallowsTheBubblesAndClosingBringsThemBack() {
    let presentation = presentation()
    presentation.showBubble(.timer)
    presentation.isExpanded = true
    presentation.refreshBubbles()
    #expect(presentation.bubbles.isEmpty)
    #expect(presentation.geometry.secondaryActivity == nil)
    #expect(!presentation.geometry.hasBubble)
    presentation.isExpanded = false
    presentation.refreshBubbles()
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .timer))
  }

  /// The close in two phases: collapse to the bare pill with the bubbles held back, regrow to the
  /// compact size, then the bubbles pinch back off; an open meanwhile cancels the rest.
  @Test func closeCollapsesBareThenRegrowsThenReleasesTheBubbles() async throws {
    let presentation = presentation()
    presentation.isExpanded = true
    presentation.beginExpansionPhase(true, animated: true, speedScale: 1)
    presentation.refreshBubbles()
    presentation.isExpanded = false
    presentation.beginExpansionPhase(false, animated: true, speedScale: 1)
    presentation.refreshBubbles()
    #expect(presentation.geometry.bareClose)
    #expect(presentation.bubbles.isEmpty, "held while the island collapses")
    let regrow = NotchPresentation.regrowDelay(speedScale: 1)
    try await Task.sleep(for: .seconds(regrow + 0.05))
    #expect(!presentation.geometry.bareClose, "regrowing to the compact size")
    #expect(presentation.bubbles.isEmpty, "bubbles wait for the regrow")
    try await Task.sleep(for: .seconds(NotchPresentation.bubbleReturnDelay(speedScale: 1) + 0.05))
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .timer))
  }

  @Test func reopeningMidCloseCancelsTheRegrow() async throws {
    let presentation = presentation()
    presentation.isExpanded = false
    presentation.beginExpansionPhase(false, animated: true, speedScale: 1)
    presentation.isExpanded = true
    presentation.beginExpansionPhase(true, animated: true, speedScale: 1)
    #expect(!presentation.geometry.bareClose)
    try await Task.sleep(for: .seconds(NotchPresentation.regrowDelay(speedScale: 1)
                                       + NotchPresentation.bubbleReturnDelay(speedScale: 1) + 0.1))
    presentation.refreshBubbles()
    #expect(presentation.bubbles.isEmpty, "open: still swallowed")
  }

  @Test func reduceMotionClosesStraightToCompact() {
    let presentation = presentation()
    presentation.isExpanded = false
    presentation.beginExpansionPhase(false, animated: false, speedScale: 1)
    presentation.refreshBubbles()
    #expect(!presentation.geometry.bareClose)
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .timer))
  }

  /// The bare pill between the phases: about twice as wide as tall on the pill (the reference's
  /// 64 × 33 px), the camera housing on a notch; never wider than the compact island.
  @Test func bareSizeIsTheSmallPillOrTheHousing() {
    let pill = NotchGeometry.dynamicIsland(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    #expect(pill.bareSize.height == pill.collapsedSize.height)
    #expect(abs(pill.bareSize.width / pill.bareSize.height - 1.94) < 0.05)
    #expect(pill.bareSize.width <= pill.collapsedSize.width)
    let notch = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), notchWidth: 185, notchHeight: 32)
    #expect(notch.bareSize.width == 185)
    var bare = pill
    bare.bareClose = true
    #expect(bare.shellSize(expanded: false) == pill.bareSize)
    #expect(bare.shellSize(expanded: true) == pill.expandedSize)
  }

  @Test func flickHandsTheNotchToTheBubblesActivity() {
    let presentation = presentation()
    presentation.lead(with: .timer)
    #expect(presentation.leader == .timer)
    #expect(presentation.activities.primary == .timer)
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .music))
  }

  @Test func openContentWaitsForTheSpringAndCloseHidesItAtOnce() async throws {
    let presentation = presentation()
    presentation.isExpanded = true
    presentation.followExpansion(true, animated: true, speedScale: 1)
    #expect(!presentation.contentRevealed, "hidden while the shell grows")
    // Repeating it (the view's onChange does) does not restart or skip the wait.
    presentation.followExpansion(true, animated: true, speedScale: 1)
    #expect(!presentation.contentRevealed)
    try await Task.sleep(for: .seconds(IslandMorphTiming.arrivalDelay(speedScale: 1) + 0.15))
    #expect(presentation.contentRevealed)
    presentation.isExpanded = false
    presentation.followExpansion(false, animated: true, speedScale: 1)
    #expect(!presentation.contentRevealed, "gone before the close animates")
  }

  @Test func aCloseBeforeTheRevealCancelsIt() async throws {
    let presentation = presentation()
    presentation.isExpanded = true
    presentation.followExpansion(true, animated: true, speedScale: 1)
    presentation.isExpanded = false
    presentation.followExpansion(false, animated: true, speedScale: 1)
    // Reopened at once: the island must not stay open and empty.
    presentation.isExpanded = true
    presentation.followExpansion(true, animated: true, speedScale: 1)
    try await Task.sleep(for: .seconds(IslandMorphTiming.arrivalDelay(speedScale: 1) + 0.15))
    #expect(presentation.contentRevealed)
  }

  /// A page change inside the open island hides the content and shows it when the layout spring
  /// reaches the arrival window; a closed island ignores it.
  @Test func pageChangeHidesThenRevealsOnTheLayoutSpring() async throws {
    let presentation = presentation()
    presentation.isExpanded = true
    presentation.followExpansion(true, animated: false)
    #expect(presentation.contentRevealed && presentation.contentMounted)
    presentation.followPageChange(reduceMotion: false, speedScale: 1)
    #expect(presentation.pageHidden, "the page hides; the capsule and halo stay (contentRevealed)")
    #expect(presentation.contentRevealed)
    let delay = IslandMorphTiming.pageArrivalDelay(speedScale: 1)
    #expect(delay > 0.2 && delay < 0.35, "the layout spring at 86%")
    try await Task.sleep(for: .seconds(delay + 0.15))
    #expect(!presentation.pageHidden)
    presentation.followPageChange(reduceMotion: true, speedScale: 1)
    #expect(!presentation.pageHidden, "Reduce Motion swaps at once")
    // A page change while the open reveal is pending must not cancel it.
    let opening = self.presentation()
    opening.isExpanded = true
    opening.followExpansion(true, animated: true, speedScale: 1)
    opening.followPageChange(reduceMotion: false, speedScale: 1)
    try await Task.sleep(for: .seconds(max(delay, IslandMorphTiming.arrivalDelay(speedScale: 1)) + 0.15))
    #expect(opening.contentRevealed && !opening.pageHidden)
    let closed = self.presentation()
    closed.followPageChange(reduceMotion: false, speedScale: 1)
    #expect(!closed.pageHidden && closed.pageReveal == nil)
  }

  @Test func unanimatedOpenShowsContentAtOnce() {
    let presentation = presentation()
    presentation.isExpanded = true
    presentation.followExpansion(true, animated: false)
    #expect(presentation.contentRevealed)
  }

  /// Only a change of what Home draws swaps the open content; the song has no card on Home and a
  /// timer card needs a running timer.
  @Test func homeCardKeyFollowsWhatHomeDraws() {
    #expect(MorphContentKey.homeCard(nil, timerRunning: true) == nil)
    #expect(MorphContentKey.homeCard(.music, timerRunning: true) == nil)
    #expect(MorphContentKey.homeCard(.timer, timerRunning: false) == nil)
    #expect(MorphContentKey.homeCard(.timer, timerRunning: true) == .timer)
    #expect(MorphContentKey.homeCard(.recording, timerRunning: false) == .recording)
    #expect(MorphContentKey(page: .clipboard, activity: nil) == MorphContentKey(page: .clipboard, activity: nil))
  }
}
