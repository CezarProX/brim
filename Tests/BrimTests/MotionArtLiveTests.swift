import AVFoundation
import Foundation
import Testing

@testable import Brim

/// Hits the real iTunes Search API, music.apple.com and Apple's HLS CDN. Off unless
/// `BRIM_LIVE_MOTION=1`, so the normal suite never needs the network.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BRIM_LIVE_MOTION"] == "1"))
struct MotionArtLiveTests {
  @Test func anAlbumWithMotionArtGivesAPlayableLoop() async throws {
    let url = try #require(await MotionArtProvider.live.videoURL(album: "Midnights", artist: "Taylor Swift"))
    #expect(url.pathExtension == "m3u8")
    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    player.isMuted = true
    defer { player.pause() }
    var waited = 0.0
    while item.status == .unknown, waited < 20 { try await Task.sleep(for: .milliseconds(250)); waited += 0.25 }
    #expect(item.status == .readyToPlay, "HLS item ended as \(item.status.rawValue): \(String(describing: item.error))")
    player.play()
    waited = 0
    while item.presentationSize.width == 0, waited < 10 { try await Task.sleep(for: .milliseconds(250)); waited += 0.25 }
    #expect(item.presentationSize.width > 100, "no video frame size after playing: \(item.presentationSize)")
  }

  @Test func anAlbumWithoutMotionArtGivesNothing() async {
    #expect(await MotionArtProvider.live.videoURL(album: "Harry's House", artist: "Harry Styles") == nil)
  }

  @Test func aSongWithoutAnAlbumIsResolvedThroughTheSongSearch() async throws {
    let url = await MotionArtProvider.live.videoURL(album: "", artist: "Taylor Swift", title: "Anti-Hero")
    #expect(url?.pathExtension == "m3u8")
  }
}
