import CoreGraphics
import Testing

@testable import Brim

/// Which floating-player buttons each source gets, and the redesigned size presets.
struct LiquidPlayerControlsTests {
  private func snapshot(_ source: NowPlayingSource, favorite: Bool? = nil, shuffle: Bool? = nil,
                        repeatMode: RepeatMode? = nil) -> NowPlayingSnapshot {
    var value = NowPlayingSnapshot(source: source, title: "Song", artist: "Artist", album: "", duration: 200, position: 10,
                                   isPlaying: true, isFavorite: favorite, isShuffling: shuffle)
    value.repeatMode = repeatMode
    return value
  }

  @Test(arguments: [NowPlayingSource.youtubeChrome, .youtubeSafari, .youtubeApp])
  func youTubeMusicGetsQueueAndLyricsButNoInventedToggles(source: NowPlayingSource) {
    let controls = LiquidPlayerControls.visible(for: snapshot(source), lyricsEnabled: true)
    #expect(controls.queue && controls.lyrics)
    #expect(!controls.favorite && !controls.shuffle && !controls.repeatMode && !controls.addToPlaylist)
    #expect(!controls.showsMore, "no empty … menu")
  }

  @Test func appleMusicGetsEverythingItReports() {
    let controls = LiquidPlayerControls.visible(for: snapshot(.music, favorite: false, shuffle: true, repeatMode: .all),
                                                lyricsEnabled: true)
    #expect(controls == LiquidPlayerControls(favorite: true, shuffle: true, repeatMode: true, addToPlaylist: true,
                                             queue: true, lyrics: true))
    #expect(controls.showsMore)
  }

  @Test func spotifyHasNoQueueAndNoPlaylist() {
    let controls = LiquidPlayerControls.visible(for: snapshot(.spotify, shuffle: false, repeatMode: .off), lyricsEnabled: false)
    #expect(!controls.queue && !controls.addToPlaylist && !controls.favorite && !controls.lyrics)
    #expect(controls.shuffle && controls.repeatMode && controls.showsMore)
  }

  @Test func expandedIsATallCoverCardAndTheSmallerSizesKeepTheirGeometry() {
    let expanded = LiquidPlayerPolicy.size(for: .expanded)
    #expect(abs(expanded.width / expanded.height - 0.557) < 0.02, "the reference card's 220 x 395 shape")
    #expect(expanded.height - expanded.width >= 240, "room under the square cover for every control")
    #expect(expanded.height <= 640, "fits a 13-inch laptop's visible frame")
    #expect(LiquidPlayerPolicy.size(for: .player) == CGSize(width: 340, height: 172))
    #expect(LiquidPlayerPolicy.size(for: .mini) == CGSize(width: 300, height: 58))
  }
}
