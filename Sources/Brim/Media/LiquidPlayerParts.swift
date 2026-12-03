import SwiftUI

/// Scrubber of the floating card: a capsule in the cover's colour with elapsed and remaining time
/// under its two ends. Dragging previews the position; releasing seeks the song that was dragged.
struct LiquidScrubber: View {
    let track: NowPlayingTrack
    let seek: (TimeInterval, NowPlayingSnapshot) -> Void
    var tint: Color = .white
    var barHeight: CGFloat = 5
    var textSize: CGFloat = 11
    @State private var preview: TimeInterval?
    @State private var dragTrack: NowPlayingSnapshot?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !track.isPlaying)) { context in
            let position = preview ?? track.position(at: context.date)
            let fraction = track.duration > 0 ? min(1, max(0, position / track.duration)) : 0
            VStack(spacing: 3) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22))
                        Capsule().fill(tint).frame(width: max(barHeight, proxy.size.width * fraction))
                    }
                    .frame(height: hovered || preview != nil ? barHeight + 3 : barHeight)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(drag(width: proxy.size.width))
                }
                .frame(height: 16)
                HStack {
                    Text(PlayerScrubber.time(position))
                    Spacer()
                    Text("-" + PlayerScrubber.time(max(0, track.duration - position)))
                }
                .font(.system(size: textSize, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
            }
            .onHover { hovered = $0 }
            .animation(NotchMotion.press(reduceMotion: reduceMotion), value: hovered)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(PlayerScrubber.time(position)) of \(PlayerScrubber.time(track.duration))")
            .accessibilityAdjustableAction { direction in
                seek(min(track.duration, max(0, position + (direction == .increment ? 5 : -5))), track.snapshot)
            }
        }
        .opacity(track.duration > 0 ? 1 : 0.35)
        .disabled(track.duration <= 0)
        .onDisappear { preview = nil; dragTrack = nil }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragTrack == nil { dragTrack = track.snapshot }
                preview = PlaybackTimeline.position(x: value.location.x, width: width, duration: track.duration)
            }
            .onEnded { value in
                defer { preview = nil; dragTrack = nil }
                guard let expected = dragTrack,
                      let target = PlaybackTimeline.position(x: value.location.x, width: width, duration: expected.duration)
                else { return }
                seek(target, expected)
            }
    }
}

/// A small translucent circle around a glyph, as beside the title on the reference card.
struct LiquidCircleLabel: View {
    let symbol: String
    var size: CGFloat = 30
    var active = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(active ? Color(red: 1, green: 0.42, blue: 0.5) : .white.opacity(0.95))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white.opacity(0.16)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
            .contentShape(Circle())
    }
}

/// Favourite and "…" beside the title. Each shows only when the player behind the song supports it.
struct LiquidTitleActions: View {
    let track: NowPlayingTrack
    @ObservedObject var model: NowPlayingModel
    let controls: LiquidPlayerControls
    var size: CGFloat = 30
    /// Observed on the visible button, not inside the menu: the list loads before the menu opens and
    /// the last add's outcome shows on the button.
    @ObservedObject var playlists: MusicPlaylistsModel = .shared

    var body: some View {
        HStack(spacing: 8) {
            if controls.favorite {
                Button(action: model.toggleFavorite) {
                    LiquidCircleLabel(symbol: track.snapshot.isFavorite == true ? "star.fill" : "star", size: size,
                                      active: track.snapshot.isFavorite == true)
                }
                .buttonStyle(IslandPressStyle(pressedScale: 0.88))
                .help("Favorite").accessibilityLabel("Favorite")
                .accessibilityAddTraits(track.snapshot.isFavorite == true ? .isSelected : [])
            }
            if controls.showsMore { moreMenu }
        }
    }

    private var moreMenu: some View {
        Menu {
            if controls.shuffle, let shuffling = track.snapshot.isShuffling {
                Button(action: model.toggleShuffle) {
                    Label("Shuffle", systemImage: shuffling ? "checkmark" : "shuffle")
                }
            }
            if controls.repeatMode, let mode = track.snapshot.repeatMode {
                Button(action: model.cycleRepeat) { Label(mode.title, systemImage: mode.symbol) }
            }
            if controls.addToPlaylist {
                Menu("Add to Playlist") {
                    if playlists.playlists.isEmpty {
                        Text(playlists.isLoading ? "Loading playlists…" : "No playlists found")
                    }
                    ForEach(playlists.playlists, id: \.self) { name in
                        Button(name) { playlists.add(to: name) }
                    }
                }
            }
        } label: {
            LiquidCircleLabel(symbol: moreSymbol, size: size)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onAppear { if controls.addToPlaylist { playlists.refresh() } }
        .help(controls.addToPlaylist ? PlaylistFeedback.help(for: playlists.outcome) : L10n.tr("More"))
        .accessibilityLabel("More")
        .accessibilityValue(controls.addToPlaylist ? PlaylistFeedback.help(for: playlists.outcome) : "")
    }

    /// After an add, the outcome (added / failed) takes the glyph's place, as on the island's button.
    private var moreSymbol: String {
        guard controls.addToPlaylist else { return "ellipsis" }
        if case .none = playlists.outcome { return "ellipsis" }
        return PlaylistFeedback.symbol(for: playlists.outcome)
    }
}

/// The output device: the glyph alone, or glyph and name, opening the list of outputs.
struct LiquidOutputMenu: View {
    @ObservedObject var outputs: AudioOutputModel
    var showsName = true
    var glyph: CGFloat = 13

    var body: some View {
        Menu {
            ForEach(outputs.devices) { device in
                Button { outputs.select(device) } label: {
                    Label(device.name, systemImage: outputs.selectedID == device.id ? "checkmark" : device.playerSymbol)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: outputs.selectedDevice?.playerSymbol ?? "laptopcomputer").font(.system(size: glyph))
                if showsName {
                    Text(outputs.selectedDevice?.name ?? L10n.tr("Output")).font(.system(size: 12, weight: .medium)).lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(0.88)).frame(minWidth: 32, minHeight: 32).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: !showsName, vertical: true)
        .help(outputs.selectedDevice?.name ?? L10n.tr("Output"))
        .accessibilityLabel("Output")
        .onAppear { outputs.refresh() }
    }
}

/// System volume, read back from the hardware; an output that refuses volume shows a dimmed slider.
struct LiquidVolumeRow: View {
    @ObservedObject var volume: PlayerVolumeModel
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var editing = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "speaker.fill").font(.system(size: 10))
            AudioSlider(value: Binding(get: { volume.level }, set: volume.setLevel), tint: .white.opacity(0.85),
                        onEditingChanged: { editing = $0 })
                .frame(height: 18)
                .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10))
        }
        .foregroundStyle(.white.opacity(0.6))
        .disabled(!volume.isAvailable)
        .opacity(volume.isAvailable ? 1 : 0.4)
        .help(volume.errorMessage ?? L10n.tr("Volume"))
        .onReceive(refresh) { _ in if !editing { volume.refresh() } }
    }
}
