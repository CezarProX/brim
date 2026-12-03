import AVFoundation
import AppKit
import Foundation
import SwiftUI

/// Apple Music's animated album cover, found without any developer key: the iTunes Search API
/// (documented, public) gives the album's page, and that page ships the cover's HLS playlist
/// (`motionDetailSquare`) in its server data. Only albums that have motion art carry it, and the
/// page layout is not a contract, so every step fails quietly into the Ken Burns drift.
/// Sent to Apple: the artist and the album name, or the song title when the player gives no album, and
/// only while the lock-screen player is open.
enum MotionArtParsing {
    static let pageHosts: Set<String> = ["music.apple.com"]
    static let videoHostSuffix = ".apple.com"

    static func searchURL(album: String, artist: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(album)"), URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        return components?.url
    }

    /// YouTube Music reports no album, so the song is searched instead: its hit carries the album page.
    static func songSearchURL(title: String, artist: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"), URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        return components?.url
    }

    /// The album page of the song hit whose title and artist match.
    static func albumPage(fromSongSearch data: Data, title: String, artist: String) -> URL? {
        struct Hit: Decodable { let trackName: String?; let artistName: String?; let collectionViewUrl: String? }
        struct Response: Decodable { let results: [Hit] }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let wantTitle = AMLLLyrics.normalized(title), wantArtist = AMLLLyrics.normalized(artist)
        guard !wantTitle.isEmpty, !wantArtist.isEmpty else { return nil }
        for hit in response.results {
            let name = AMLLLyrics.normalized(hit.trackName ?? ""), by = AMLLLyrics.normalized(hit.artistName ?? "")
            guard !name.isEmpty, !by.isEmpty, name == wantTitle || name.hasPrefix(wantTitle) || wantTitle.hasPrefix(name),
                  by.contains(wantArtist) || wantArtist.contains(by), let raw = hit.collectionViewUrl,
                  var parts = URLComponents(string: raw), parts.scheme == "https", let host = parts.host,
                  pageHosts.contains(host) else { continue }
            parts.query = nil
            return parts.url
        }
        return nil
    }

    /// The album page of the search hit whose name and artist match, never an unrelated first hit.
    static func albumPage(fromSearch data: Data, album: String, artist: String) -> URL? {
        struct Hit: Decodable { let collectionName: String?; let artistName: String?; let collectionViewUrl: String? }
        struct Response: Decodable { let results: [Hit] }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let wantAlbum = AMLLLyrics.normalized(album), wantArtist = AMLLLyrics.normalized(artist)
        guard !wantAlbum.isEmpty else { return nil }
        for hit in response.results {
            let name = AMLLLyrics.normalized(hit.collectionName ?? "")
            let by = AMLLLyrics.normalized(hit.artistName ?? "")
            let sameAlbum = name == wantAlbum || name.hasPrefix(wantAlbum) || wantAlbum.hasPrefix(name) && !name.isEmpty
            let sameArtist = wantArtist.isEmpty || by.contains(wantArtist) || wantArtist.contains(by)
            guard sameAlbum, sameArtist, let raw = hit.collectionViewUrl, var parts = URLComponents(string: raw),
                  parts.scheme == "https", let host = parts.host, pageHosts.contains(host) else { continue }
            parts.query = nil
            return parts.url
        }
        return nil
    }

    /// The square motion cover's playlist inside an album page, or nil when the album has none.
    static func videoURL(fromAlbumPage html: String) -> URL? {
        guard let open = html.range(of: "id=\"serialized-server-data\">"),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(html[open.upperBound..<close.lowerBound].utf8))
        else { return nil }
        return find(motion: json)
    }

    private static func find(motion node: Any) -> URL? {
        if let dictionary = node as? [String: Any] {
            if let square = dictionary["motionDetailSquare"] as? [String: Any], let url = trusted(square["video"]) { return url }
            for value in dictionary.values { if let url = find(motion: value) { return url } }
        } else if let list = node as? [Any] {
            for value in list { if let url = find(motion: value) { return url } }
        }
        return nil
    }

    private static func trusted(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text), url.scheme == "https",
              let host = url.host, host.hasSuffix(videoHostSuffix), url.pathExtension == "m3u8" else { return nil }
        return url
    }
}

struct MotionArtProvider: Sendable {
    let fetch: @Sendable (URL) async throws -> Data

    static let maxBytes = 2_000_000
    static let live = MotionArtProvider(fetch: { url in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 14
        configuration.httpCookieStorage = nil
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko)",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession(configuration: configuration).data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count <= maxBytes
        else { throw URLError(.badServerResponse) }
        return data
    })

    func videoURL(album: String, artist: String, title: String = "") async -> URL? {
        guard let page = await albumPage(album: album, artist: artist, title: title),
              let html = try? await fetch(page), let text = String(data: html, encoding: .utf8)
        else { return nil }
        return MotionArtParsing.videoURL(fromAlbumPage: text)
    }

    private func albumPage(album: String, artist: String, title: String) async -> URL? {
        if album.isEmpty {
            guard let search = MotionArtParsing.songSearchURL(title: title, artist: artist), let found = try? await fetch(search)
            else { return nil }
            return MotionArtParsing.albumPage(fromSongSearch: found, title: title, artist: artist)
        }
        guard let search = MotionArtParsing.searchURL(album: album, artist: artist), let found = try? await fetch(search)
        else { return nil }
        return MotionArtParsing.albumPage(fromSearch: found, album: album, artist: artist)
    }
}

/// The motion cover for the playing album: looked up once per album, "none" remembered too.
@MainActor
final class MotionArtModel: ObservableObject {
    static let shared = MotionArtModel()

    @Published private(set) var videoURL: URL?
    private var cache: [String: URL?] = [:]
    private var currentKey: String?
    private var task: Task<Void, Never>?
    private let provider: MotionArtProvider

    init(provider: MotionArtProvider = .live) { self.provider = provider }

    func prepare(track: NowPlayingTrack, enabled: Bool) {
        // A player without an album (YouTube Music) is looked up by song, which needs title and artist.
        let known = !track.album.isEmpty || (!track.title.isEmpty && !track.artist.isEmpty)
        guard enabled, known else {
            task?.cancel()
            currentKey = nil
            if videoURL != nil { videoURL = nil }
            return
        }
        let key = track.album.isEmpty ? "\(track.artist)|song|\(track.title)" : "\(track.artist)|\(track.album)"
        guard key != currentKey else { return }
        currentKey = key
        task?.cancel()
        if let known = cache[key] {
            videoURL = known
            return
        }
        videoURL = nil
        let provider = provider, album = track.album, artist = track.artist, title = track.title
        task = Task { [weak self] in
            let url = await provider.videoURL(album: album, artist: artist, title: title)
            guard !Task.isCancelled, let self else { return }
            self.cache[key] = .some(url)
            if self.currentKey == key { self.videoURL = url }
        }
    }

    /// Render and test hook.
    func inject(_ url: URL?) { videoURL = url; currentKey = "injected" }
}

/// A muted, endlessly looping video filling its frame. It never takes the display awake by itself.
struct LoopingVideoView: NSViewRepresentable {
    let url: URL
    let playing: Bool

    func makeNSView(context: Context) -> LoopingVideoNSView { LoopingVideoNSView(url: url) }

    func updateNSView(_ view: LoopingVideoNSView, context: Context) {
        view.setPlaying(playing)
    }

    static func dismantleNSView(_ view: LoopingVideoNSView, coordinator: ()) { view.stop() }
}

final class LoopingVideoNSView: NSView {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL) {
        super.init(frame: .zero)
        wantsLayer = true
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        self.layer = layer
        player.play()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setPlaying(_ playing: Bool) {
        if playing, player.timeControlStatus == .paused { player.play() }
        if !playing, player.timeControlStatus != .paused { player.pause() }
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}
