import Foundation
import Testing

@testable import Brim

/// 1.1.1: voice messages, the attach button and Lock Screen motion art are on by default, and the
/// `--demo` real-send commands parse without ever sending anything here.
@Suite struct MessagesDefaultsTests {
  private func fresh() -> AppSettings {
    AppSettings(defaults: UserDefaults(suiteName: "qs-defaults-\(UUID().uuidString)")!)
  }

  @Test func fileSendingIsOnByDefaultAndTheKeyStillTurnsItOff() {
    let settings = fresh()
    #expect(settings.messagesFileSendingEnabled)
    settings.defaults.set(false, forKey: "messagesFileSending")
    #expect(!settings.messagesFileSendingEnabled)
  }

  @Test func motionArtIsOnByDefaultAndCanBeSwitchedOff() {
    let settings = fresh()
    #expect(settings.lockScreenMotionArt)
    settings.lockScreenMotionArt = false
    #expect(!settings.lockScreenMotionArt)
  }
}

/// Motion art is on by default now, so its quiet paths matter: no lookup unless the player asks with
/// the setting on, and a failed lookup leaves the still cover (no video URL, no error state).
@MainActor @Suite struct MotionArtDefaultOnTests {
  private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func bump() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
  }

  private let track = NowPlayingTrack(
    snapshot: NowPlayingSnapshot(source: .music, title: "Blue Hour", artist: "Kestrel", album: "Long Light",
                                 duration: 100, position: 0, isPlaying: true), artwork: nil)

  @Test func nothingIsFetchedWithTheSettingOff() async throws {
    let calls = Calls()
    let model = MotionArtModel(provider: MotionArtProvider(fetch: { _ in calls.bump(); return Data() }))
    model.prepare(track: track, enabled: false)
    try await Task.sleep(for: .milliseconds(200))
    #expect(calls.value == 0)
    #expect(model.videoURL == nil)
  }

  @Test func aFailedLookupLeavesTheStillCover() async throws {
    let calls = Calls()
    let model = MotionArtModel(provider: MotionArtProvider(fetch: { _ in
      calls.bump()
      throw URLError(.notConnectedToInternet)
    }))
    model.prepare(track: track, enabled: true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(calls.value == 1)
    #expect(model.videoURL == nil)
    let layers = LockSplitLayers.plan(motionArt: true, hasVideo: model.videoURL != nil, clockDepth: false, hasMask: false,
                                      reduceMotion: false)
    #expect(layers.video == false)  // the still cover (with its slow drift) is what shows
  }

  /// The only caller of the lookup is the split player scene, which exists only while the lock-screen
  /// player is open: nothing else in the app reaches `MotionArtModel.prepare`.
  @Test func onlyTheLockScreenPlayerStartsALookup() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/Brim")
    let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
    var callers: [String] = []
    for case let url as URL in files where url.pathExtension == "swift" {
      let text = try String(contentsOf: url, encoding: .utf8)
      if text.contains("motion.prepare(") || text.contains("MotionArtModel.shared.prepare(") { callers.append(url.lastPathComponent) }
    }
    #expect(callers == ["LockSplitPlayerScene.swift"])
  }
}

@Suite struct DemoRealSendCommandTests {
  @Test func sendTextTakesHandleTextAndLogPath() {
    let command = DemoCommand.parse("sendtext +40700000000 hello there, it's me /tmp/brim-send.txt")
    #expect(command == .sendText(recipient: "+40700000000", text: "hello there, it's me",
                                 log: URL(fileURLWithPath: "/tmp/brim-send.txt")))
  }

  @Test func sendFileKeepsSpacesInThePath() {
    let command = DemoCommand.parse("sendfile someone@example.com /Users/me/Pictures/Brim Messages/Voice 1.caf /tmp/r.txt")
    #expect(command == .sendFile(recipient: "someone@example.com",
                                 file: URL(fileURLWithPath: "/Users/me/Pictures/Brim Messages/Voice 1.caf"),
                                 log: URL(fileURLWithPath: "/tmp/r.txt")))
  }

  @Test func malformedLinesAreRejected() {
    #expect(DemoCommand.parse("sendtext +40700000000 /tmp/r.txt") == nil)  // no text
    #expect(DemoCommand.parse("sendtext +40700000000 hi relative.txt") == nil)  // log path not absolute
    #expect(DemoCommand.parse("sendfile +40700000000 relative/file.caf /tmp/r.txt") == nil)
    #expect(DemoCommand.parse("sendfile +40700000000") == nil)
  }

  @Test func theseLinesAreKeptOutOfThePublicLog() {
    #expect(DemoCommand.isPrivate("sendtext +40 hi /tmp/x"))
    #expect(DemoCommand.isPrivate("SENDFILE a /b /c"))
    #expect(!DemoCommand.isPrivate("open home"))
  }

  @Test func resultLinesCarryTheExactFailure() {
    #expect(DemoMessagesSendLine.make("sendfile", .success(())) == "OK sendfile")
    let line = DemoMessagesSendLine.make("sendtext", .failure(.scriptFailed("execution error: Not authorized (-1743)")))
    #expect(line.hasPrefix("FAILED sendtext: scriptFailed(\"execution error: Not authorized (-1743)\")"))
  }
}
