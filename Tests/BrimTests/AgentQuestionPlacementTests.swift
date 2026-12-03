import CoreGraphics
import Testing

@testable import Brim

@Suite("Agent question popup placement")
struct AgentQuestionPlacementTests {
  let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
  let size = CGSize(width: 400, height: 200)

  @Test func sitsCenteredUnderTheCameraUntilMoved() {
    let frame = AgentQuestionPlacement.frame(size: size, screen: screen, safeTop: 32, anchor: nil)
    #expect(frame == CGRect(x: 556, y: 982 - 32 - 200 - 4, width: 400, height: 200))
  }

  @Test func staysWhereTheUserDraggedIt() {
    let dragged = CGRect(x: 100, y: 300, width: 400, height: 200)
    let anchor = AgentQuestionPlacement.anchor(of: dragged)
    #expect(AgentQuestionPlacement.frame(size: size, screen: screen, safeTop: 32, anchor: anchor) == dragged)
  }

  @Test func aTallerCardGrowsDownFromTheSameTopEdge() {
    let anchor = AgentQuestionPlacement.anchor(of: CGRect(x: 100, y: 300, width: 400, height: 200))
    let taller = AgentQuestionPlacement.frame(size: CGSize(width: 400, height: 260), screen: screen, safeTop: 32, anchor: anchor)
    #expect(taller.maxY == 500)
    #expect(taller.midX == 300)
  }

  @Test func aSavedSpotOffTheScreenIsPulledBackIn() {
    let anchor = CGPoint(x: 5000, y: -400)
    let frame = AgentQuestionPlacement.frame(size: size, screen: screen, safeTop: 32, anchor: anchor)
    #expect(screen.contains(frame))
  }

  @Test func anchorSurvivesStorage() {
    let anchor = CGPoint(x: 312.5, y: 640)
    #expect(AgentQuestionPlacement.decode(AgentQuestionPlacement.encode(anchor)) == anchor)
    #expect(AgentQuestionPlacement.decode("junk") == nil)
  }
}
