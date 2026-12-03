import Foundation

/// Which buttons the floating player shows for the playing song. A button appears only when the
/// player behind the song really supports it: Apple Music reports favourite, shuffle and repeat and
/// takes Add to Playlist; Spotify reports shuffle and repeat but has no queue; YouTube Music (Chrome,
/// Safari or the app) has a queue and lyrics but exposes no favourite, shuffle or repeat state.
struct LiquidPlayerControls: Equatable {
    var favorite = false
    var shuffle = false
    var repeatMode = false
    var addToPlaylist = false
    var queue = false
    var lyrics = false

    /// The "…" menu holds shuffle, repeat and Add to Playlist; with none of them it is not shown.
    var showsMore: Bool { shuffle || repeatMode || addToPlaylist }

    static func visible(for snapshot: NowPlayingSnapshot, lyricsEnabled: Bool) -> LiquidPlayerControls {
        LiquidPlayerControls(favorite: snapshot.isFavorite != nil,
                             shuffle: snapshot.isShuffling != nil,
                             repeatMode: snapshot.repeatMode != nil,
                             addToPlaylist: snapshot.source == .music,
                             queue: QueueCapability.supportsQueue(snapshot.source),
                             lyrics: lyricsEnabled)
    }
}
