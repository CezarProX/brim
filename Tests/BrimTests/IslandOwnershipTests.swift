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

  /// A bubble clicked: its activity is selected, the island opens, and the song moves to the slot
  /// the clicked bubble leaves (the agent keeps its side).
  @Test func refreshAfterOpeningOnABubblePutsTheSongInItsSlot() {
    let presentation = presentation()
    presentation.showBubble(.timer)
    presentation.isExpanded = true
    presentation.refreshBubbles()
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .music))
    #expect(presentation.geometry.secondaryActivity == .music)
    // Closing hands the island back to the song; the timer returns to its bubble.
    presentation.isExpanded = false
    presentation.refreshBubbles()
    #expect(presentation.bubbles == IslandBubblePair(leading: .agent, trailing: .timer))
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
