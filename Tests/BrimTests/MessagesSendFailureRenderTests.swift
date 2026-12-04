import AppKit
import SwiftUI
import Testing

@testable import Brim

/// Offscreen renders of the Messages banner when a send fails: the voice message stays recorded with
/// the reason under it, and a text reply keeps its draft with the reason under the bar. The card height
/// comes from `NotificationCardMetrics`, as in the shell, so a clipped line shows up here.
/// PNG: <repo>/.context/renders/messages-banner-send-failures.png
@MainActor
@Suite(.serialized)
struct MessagesSendFailureRenderTests {
  private func island<V: View>(_ card: V, height: CGFloat) -> some View {
    card
      .frame(width: NotificationCardMetrics.width, height: height, alignment: .top)
      .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30, style: .continuous))
      .clipped()
  }

  @Test func sendFailures() async throws {
    typealias M = NotificationCardMetrics
    let sam = NotificationContent(bundleID: NotificationApps.messages, appName: "Messages", title: "Sam",
                                  body: "Done! See you at 10")
    let levels: [Double] = (0..<60).map { 0.25 + 0.6 * abs(sin(Double($0) * 0.55)) }
    let memo = VoiceNote(url: URL(fileURLWithPath: "/tmp/voice.caf"), duration: 3.4, levels: levels)
    let recorded = VoiceNoteRecorder(previewState: .recorded(memo), levels: levels, elapsed: 3.4)
    let idle = VoiceNoteRecorder(previewState: .idle, levels: [], elapsed: 0)
    let denied = VoiceNoteRecorder(previewState: .failed(.microphoneDenied), levels: [], elapsed: 0)
    let player = VoiceNotePlayer()
    let failedLayout = M.height(M.Layout(replyBar: true, replyCaption: true))

    func card(_ voice: VoiceNoteRecorder, _ error: ReplyError?, draft: String = "") -> some View {
      island(NotificationCardView(content: sam, replyState: error.map { .failed($0.message) } ?? .idle,
                                  draft: .constant(draft), voice: voice, player: player),
             height: error == nil && voice !== denied ? M.height(M.Layout(replyBar: true)) : failedLayout)
    }

    let sheet = VStack(spacing: 22) {
      card(recorded, .messagesFileNotSent)
      card(recorded, .messagesTimedOut)
      card(idle, .messagesAutomationDenied, draft: "Save me a spot!")
      card(idle, .messagesConversationMissing, draft: "Save me a spot!")
      card(denied, nil)
    }
    .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(MessagesBannerStatesRenderTests.backdrop)
    try await MessagesBannerStatesRenderTests.shoot(sheet, size: CGSize(width: 372 + 56, height: 900),
                                                    name: "messages-banner-send-failures")
  }

  @Test func theCardGrowsForTheLineUnderTheBar() {
    typealias M = NotificationCardMetrics
    #expect(M.height(M.Layout(replyBar: true, replyCaption: true)) == M.withReply + M.captionLine)
    #expect(M.height(M.Layout(replyBar: true, linking: true, replyCaption: true)) == M.linking)
    #expect(M.height(M.Layout(replyBar: true, sent: .text("x"), replyCaption: true)) == M.plain)
  }
}
