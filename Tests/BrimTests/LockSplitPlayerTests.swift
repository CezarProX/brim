import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import Brim

struct LockSplitLayoutTests {
  static let sizes = [CGSize(width: 1512, height: 982), CGSize(width: 3456, height: 2234),
                      CGSize(width: 1280, height: 800), CGSize(width: 800, height: 500)]

  @Test(arguments: sizes) func artworkTakesAboutFiftyFivePercent(size: CGSize) {
    let layout = LockSplitLayout(size: size)
    #expect(abs(layout.artwork.width / size.width - 0.55) < 0.01)
    #expect(layout.artwork.height == size.height)
  }

  @Test(arguments: sizes) func everyPieceStaysOnScreenAndInItsSide(size: CGSize) {
    let layout = LockSplitLayout(size: size)
    for frame in [layout.controls, layout.outputButton, layout.lyrics, layout.clock, layout.toggle, layout.depthClock] {
      #expect(layout.contains(frame))
    }
    #expect(layout.artwork.contains(layout.controls))
    #expect(layout.artwork.contains(layout.outputButton))
    #expect(layout.lyrics.minX >= layout.artwork.maxX)
    #expect(layout.lyrics.minY >= layout.clock.maxY)
    #expect(layout.lyrics.maxY <= layout.toggle.minY)
    #expect(layout.controls.maxY <= layout.outputButton.minY)
  }

  @Test(arguments: sizes) func theDepthClockStaysInsideTheUnfadedCover(size: CGSize) {
    let layout = LockSplitLayout(size: size)
    // The cover fades into the right column over its last fifth; the drift needs a margin too.
    #expect(layout.depthClock.minX >= layout.artwork.width * 0.04)
    #expect(layout.depthClock.maxX <= layout.artwork.width * 0.8)
  }

  @Test func theActiveLyricLineRestsInTheUpperThird() {
    #expect(LockSplitLayout.lyricsAnchor <= 1.0 / 3)
    #expect(LockSplitLayout.lyricsAnchor > 0.1)
  }

  @Test func aDegenerateSizeDoesNotCrash() {
    let layout = LockSplitLayout(size: .zero)
    #expect(layout.lyrics.width >= 0 && layout.lyrics.height >= 0)
  }
}

struct LockSplitPanelTests {
  @Test func queueWithoutAQueueFallsBackToLyrics() {
    #expect(LockSplitPanel.resolve(.queue, hasQueue: false, hasLyrics: true) == .lyrics)
    #expect(LockSplitPanel.resolve(.queue, hasQueue: true, hasLyrics: true) == .queue)
  }

  @Test func missingLyricsMakeWayForTheQueue() {
    #expect(LockSplitPanel.resolve(.lyrics, hasQueue: true, hasLyrics: false) == .queue)
    #expect(LockSplitPanel.resolve(.lyrics, hasQueue: false, hasLyrics: false) == .lyrics)
    #expect(LockSplitPanel.resolve(.lyrics, hasQueue: true, hasLyrics: true) == .lyrics)
  }

  @Test func outputIsAlwaysAllowedAndTheToggleNeedsAQueue() {
    #expect(LockSplitPanel.resolve(.output, hasQueue: false, hasLyrics: false) == .output)
    #expect(LockSplitPanel.showsToggle(hasQueue: false) == false)
    #expect(LockSplitPanel.showsToggle(hasQueue: true))
  }
}

struct LockSplitLayersTests {
  @Test func aPlayingVideoReplacesTheDriftAndTheDepthClock() {
    let layers = LockSplitLayers.plan(motionArt: true, hasVideo: true, clockDepth: true, hasMask: true, reduceMotion: false)
    #expect(layers == LockSplitLayers(video: true, drift: false, depthClock: false))
  }

  @Test func withoutAVideoTheCoverDriftsAndTheClockSitsBehindTheSubject() {
    let layers = LockSplitLayers.plan(motionArt: true, hasVideo: false, clockDepth: true, hasMask: true, reduceMotion: false)
    #expect(layers == LockSplitLayers(video: false, drift: true, depthClock: true))
  }

  @Test func noSubjectOrAHiddenClockMeansNoDepthClock() {
    #expect(LockSplitLayers.plan(motionArt: true, hasVideo: false, clockDepth: true, hasMask: false, reduceMotion: false).depthClock == false)
    #expect(LockSplitLayers.plan(motionArt: true, hasVideo: false, clockDepth: true, hasMask: true, clockVisibility: 0.1,
                                 reduceMotion: false).depthClock == false)
  }

  @Test func reduceMotionAndTheSettingsStillCover() {
    let calm = LockSplitLayers.plan(motionArt: true, hasVideo: true, clockDepth: false, hasMask: true, reduceMotion: true)
    #expect(calm == LockSplitLayers(video: false, drift: false, depthClock: false))
    let off = LockSplitLayers.plan(motionArt: false, hasVideo: true, clockDepth: true, hasMask: true, reduceMotion: false)
    #expect(off == LockSplitLayers(video: false, drift: false, depthClock: true))
  }
}

struct LockLyricsScrollTests {
  private let plain = LRCParser.parse("[00:10.00]one\n[00:20.00]two\n[00:30.00]three")
  private let timed = LRCParser.parse("[00:10.00]<00:10.00>one <00:10.50>more\n[00:20.00]<00:20.00>two <00:20.50>more")

  @Test func wordsLightOnlyWhenTheSourceHasWordTiming() {
    #expect(LockLyricsScroll.highlight(for: plain) == .line)
    #expect(LockLyricsScroll.highlight(for: timed) == .words)
  }

  @Test func theColumnFollowsTheActiveLineAndWaitsAtTheFirstBeforeItStarts() {
    #expect(LockLyricsScroll.position(lyrics: plain, time: 2) == 0)
    #expect(LockLyricsScroll.position(lyrics: plain, time: 21) == 1)
    #expect(LockLyricsScroll.position(lyrics: plain, time: 999) == 2)
    // A hair before a line starts the lookahead already moves on.
    #expect(LockLyricsScroll.position(lyrics: plain, time: 19.95) == 1)
  }
}

struct ClockDepthTests {
  private func image(width: Int, height: Int, alphaIn rect: CGRect?) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if let rect {
      context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      context.fill(rect)
    }
    return context.makeImage()!
  }

  @Test func policyWantsASubjectThatIsNeitherATinySpeckNorTheWholePicture() {
    #expect(ClockDepthPolicy.accepts(coverage: 0.3))
    #expect(!ClockDepthPolicy.accepts(coverage: 0.01))
    #expect(!ClockDepthPolicy.accepts(coverage: 0.95))
    #expect(!ClockDepthPolicy.accepts(coverage: .nan))
    #expect(ClockDepthPolicy.clockStaysVisible(0.8))
    #expect(!ClockDepthPolicy.clockStaysVisible(0.1))
  }

  @Test func visibleShareReadsHowMuchOfTheClockTheSubjectCovers() {
    // The subject fills the left half of a square cover.
    let cutout = ClockDepthCutout(image: image(width: 200, height: 200, alphaIn: CGRect(x: 0, y: 0, width: 100, height: 200)),
                                  coverage: 0.5)
    let frame = CGSize(width: 400, height: 400)
    #expect(cutout.visibleShare(of: CGRect(x: 0, y: 100, width: 200, height: 100), in: frame) < 0.05)
    #expect(cutout.visibleShare(of: CGRect(x: 200, y: 100, width: 200, height: 100), in: frame) > 0.95)
    let half = cutout.visibleShare(of: CGRect(x: 100, y: 100, width: 200, height: 100), in: frame)
    #expect(abs(half - 0.5) < 0.1)
  }

  @Test func visibleShareFollowsTheAspectFillCrop() {
    // Square cover filling a wide frame: only the middle band of the picture shows, so a subject that
    // sits in the cropped-away top never covers the clock.
    let cutout = ClockDepthCutout(image: image(width: 200, height: 200, alphaIn: CGRect(x: 0, y: 150, width: 200, height: 50)),
                                  coverage: 0.25)
    // Alpha at the top rows of the picture (CoreGraphics y is bottom-up): the frame crops them away.
    let share = cutout.visibleShare(of: CGRect(x: 0, y: 0, width: 400, height: 100), in: CGSize(width: 400, height: 100))
    #expect(share > 0.9)
  }

  @Test func anEmptyGridNeverHidesTheClock() {
    let cutout = ClockDepthCutout(image: image(width: 8, height: 8, alphaIn: nil), coverage: 0.2, alphaGrid: [])
    #expect(cutout.visibleShare(of: CGRect(x: 0, y: 0, width: 10, height: 10), in: CGSize(width: 10, height: 10)) == 1)
  }

  @Test func aCoverWithoutASubjectGivesNoCutout() {
    // A plain gradient has no foreground: the scene must simply skip the effect.
    let side = 256
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [CGColor(red: 0.9, green: 0.3, blue: 0.4, alpha: 1),
                                       CGColor(red: 0.2, green: 0.1, blue: 0.7, alpha: 1)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
    #expect(ClockDepthRenderer.cutout(from: context.makeImage()!) == nil)
  }

  @MainActor @Test func theModelComputesOncePerSongAndKeepsNoneAsNone() async throws {
    let calls = Counter()
    let model = ClockDepthModel(compute: { _ in calls.bump(); return nil })
    let picture = NSImage(cgImage: image(width: 16, height: 16, alphaIn: nil), size: NSSize(width: 16, height: 16))
    model.prepare(image: picture, key: "song-a")
    model.prepare(image: picture, key: "song-a")
    try await Task.sleep(for: .milliseconds(300))
    #expect(calls.value == 1)
    #expect(model.cutout == nil)
    model.prepare(image: picture, key: "song-b")
    try await Task.sleep(for: .milliseconds(300))
    #expect(calls.value == 2)
  }

  @MainActor @Test func aCoverlessSongClearsTheCutout() {
    let model = ClockDepthModel(compute: { _ in nil })
    let cutout = ClockDepthCutout(image: image(width: 4, height: 4, alphaIn: nil), coverage: 0.3)
    model.inject(cutout, key: "a")
    #expect(model.cutout != nil)
    model.prepare(image: nil, key: "b")
    #expect(model.cutout == nil)
  }
}

private final class URLLog: @unchecked Sendable {
  private let lock = NSLock()
  private var seen: [URL] = []
  func add(_ url: URL) { lock.lock(); seen.append(url); lock.unlock() }
  var urls: [URL] { lock.lock(); defer { lock.unlock() }; return seen }
}

private final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func bump() { lock.lock(); count += 1; lock.unlock() }
  var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

struct MotionArtParsingTests {
  static let search = """
  {"resultCount":3,"results":[
   {"collectionName":"Other Album","artistName":"Somebody Else","collectionViewUrl":"https://music.apple.com/us/album/other/1?uo=4"},
   {"collectionName":"Long Light - Single","artistName":"Kestrel","collectionViewUrl":"https://music.apple.com/us/album/long-light-single/2?uo=4"},
   {"collectionName":"Long Light","artistName":"Kestrel","collectionViewUrl":"https://evil.example.com/album/3"}]}
  """

  static func page(video: String) -> String {
    """
    <html><body><script type="application/json" id="serialized-server-data">{"data":[{"data":{"sections":[{"items":[
    {"videoArtwork":{"dictionary":{"motionDetailSquare":{"previewFrame":{},"video":"\(video)"}}}}]}]}}]}</script></body></html>
    """
  }

  @Test func theSearchHitMustMatchTheAlbumAndTheArtistAndLiveOnApplesMusicHost() {
    let url = MotionArtParsing.albumPage(fromSearch: Data(Self.search.utf8), album: "Long Light", artist: "Kestrel")
    #expect(url?.absoluteString == "https://music.apple.com/us/album/long-light-single/2")
  }

  @Test func noMatchingHitMeansNoPage() {
    #expect(MotionArtParsing.albumPage(fromSearch: Data(Self.search.utf8), album: "Unknown", artist: "Kestrel") == nil)
    #expect(MotionArtParsing.albumPage(fromSearch: Data("not json".utf8), album: "Long Light", artist: "Kestrel") == nil)
    #expect(MotionArtParsing.albumPage(fromSearch: Data(Self.search.utf8), album: "", artist: "Kestrel") == nil)
  }

  @Test func theMotionPlaylistIsFoundInTheServerData() {
    let url = MotionArtParsing.videoURL(fromAlbumPage: Self.page(video: "https://mvod.itunes.apple.com/a/b/P1_default.m3u8"))
    #expect(url?.host == "mvod.itunes.apple.com")
  }

  @Test func onlyApplePlaylistsOverHTTPSAreTrusted() {
    #expect(MotionArtParsing.videoURL(fromAlbumPage: Self.page(video: "https://evil.example.com/x.m3u8")) == nil)
    #expect(MotionArtParsing.videoURL(fromAlbumPage: Self.page(video: "http://mvod.itunes.apple.com/x.m3u8")) == nil)
    #expect(MotionArtParsing.videoURL(fromAlbumPage: Self.page(video: "https://mvod.itunes.apple.com/x.mp4")) == nil)
  }

  @Test func anAlbumWithoutMotionArtOrAShellPageGivesNothing() {
    #expect(MotionArtParsing.videoURL(fromAlbumPage: "<html><body>shell</body></html>") == nil)
    let bare = "<script type=\"application/json\" id=\"serialized-server-data\">{\"data\":[]}</script>"
    #expect(MotionArtParsing.videoURL(fromAlbumPage: bare) == nil)
  }

  static let songSearch = """
  {"resultCount":2,"results":[
   {"trackName":"Blue Hour (Live)","artistName":"Someone Else","collectionViewUrl":"https://music.apple.com/us/album/live/9?i=1"},
   {"trackName":"Blue Hour","artistName":"Kestrel","collectionViewUrl":"https://music.apple.com/us/album/long-light/2?i=3&uo=4"}]}
  """

  @Test func aSongWithoutAnAlbumIsFoundThroughItsSongHit() {
    let url = MotionArtParsing.albumPage(fromSongSearch: Data(Self.songSearch.utf8), title: "Blue Hour", artist: "Kestrel")
    #expect(url?.absoluteString == "https://music.apple.com/us/album/long-light/2")
    #expect(MotionArtParsing.albumPage(fromSongSearch: Data(Self.songSearch.utf8), title: "Blue Hour", artist: "") == nil)
    #expect(MotionArtParsing.albumPage(fromSongSearch: Data(Self.songSearch.utf8), title: "Other", artist: "Kestrel") == nil)
  }

  @Test func theProviderUsesTheSongSearchWhenThereIsNoAlbum() async {
    let seen = URLLog()
    let provider = MotionArtProvider(fetch: { url in
      seen.add(url)
      if url.host == "itunes.apple.com" { return Data(Self.songSearch.utf8) }
      return Data(Self.page(video: "https://mvod.itunes.apple.com/a/P_default.m3u8").utf8)
    })
    let url = await provider.videoURL(album: "", artist: "Kestrel", title: "Blue Hour")
    #expect(url?.pathExtension == "m3u8")
    #expect(seen.urls.first?.query?.contains("entity=song") == true)
  }

  @MainActor @Test func aYouTubeStyleTrackWithoutAnAlbumIsStillLookedUp() async throws {
    let calls = Counter()
    let model = MotionArtModel(provider: MotionArtProvider(fetch: { _ in calls.bump(); return Data() }))
    let track = NowPlayingTrack(snapshot: NowPlayingSnapshot(source: .youtubeApp, title: "Blue Hour", artist: "Kestrel", album: "",
                                                             duration: 100, position: 0, isPlaying: true), artwork: nil)
    model.prepare(track: track, enabled: true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(calls.value == 1)
  }

  @Test func theProviderChainsSearchThenPage() async {
    let provider = MotionArtProvider(fetch: { url in
      if url.host == "itunes.apple.com" { return Data(Self.search.utf8) }
      return Data(Self.page(video: "https://mvod.itunes.apple.com/a/P_default.m3u8").utf8)
    })
    let url = await provider.videoURL(album: "Long Light", artist: "Kestrel")
    #expect(url?.pathExtension == "m3u8")
  }

  @Test func aFailingNetworkIsQuiet() async {
    let provider = MotionArtProvider(fetch: { _ in throw URLError(.notConnectedToInternet) })
    #expect(await provider.videoURL(album: "Long Light", artist: "Kestrel") == nil)
  }

  @MainActor @Test func theModelAsksOncePerAlbumAndRemembersNone() async throws {
    let calls = Counter()
    let model = MotionArtModel(provider: MotionArtProvider(fetch: { _ in calls.bump(); return Data() }))
    let track = NowPlayingTrack(snapshot: NowPlayingSnapshot(source: .music, title: "t", artist: "Kestrel", album: "Long Light",
                                                             duration: 100, position: 0, isPlaying: true), artwork: nil)
    model.prepare(track: track, enabled: true)
    try await Task.sleep(for: .milliseconds(200))
    let first = calls.value
    model.prepare(track: track, enabled: true)
    try await Task.sleep(for: .milliseconds(100))
    #expect(first == 1)
    #expect(calls.value == first)
    #expect(model.videoURL == nil)
  }

  @MainActor @Test func nothingIsRequestedWhenTheSettingIsOff() async throws {
    let calls = Counter()
    let model = MotionArtModel(provider: MotionArtProvider(fetch: { _ in calls.bump(); return Data() }))
    let track = NowPlayingTrack(snapshot: NowPlayingSnapshot(source: .music, title: "t", artist: "a", album: "b",
                                                             duration: 100, position: 0, isPlaying: true), artwork: nil)
    model.prepare(track: track, enabled: false)
    try await Task.sleep(for: .milliseconds(100))
    #expect(calls.value == 0)
  }
}
