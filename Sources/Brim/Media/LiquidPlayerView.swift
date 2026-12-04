import SwiftUI

/// What the floating window shows beside the transport controls when Expanded.
enum LiquidPlayerPanel: Equatable {
    case cover, queue, lyrics
    /// Lyrics drawn straight over the window (no box), with the controls on a soft scrim.
    case floatingLyrics

    var isLyrics: Bool { self == .lyrics || self == .floatingLyrics }
    /// The panel the Lyrics button opens, per the "Floating lyrics" setting.
    static func lyricsPanel(floating: Bool) -> LiquidPlayerPanel { floating ? .floatingLyrics : .lyrics }
}

/// The floating Liquid Player: a card filled by the cover that morphs between Mini, Player and
/// Expanded as its height changes (the controller drives `height` from a two-finger vertical swipe).
/// Mini is a strip with the cover on the left melting into its own blur; Player lays the controls over
/// the cover; Expanded is the tall card, square cover on top extended down by its blur, every control
/// over the lower part. It reads the same `NowPlayingModel` the island does, so every source the
/// island plays (Apple Music, Spotify, YouTube Music in Chrome, Safari or the app) works here too.
struct LiquidPlayerView: View {
    @ObservedObject var model: NowPlayingModel
    @ObservedObject var queue: PlayingNextModel = .shared
    @ObservedObject var outputs: AudioOutputModel = .shared
    var lyrics: LyricsModel = .shared
    var height: CGFloat
    var onClose: () -> Void = {}
    var onCycle: () -> Void = {}
    var onChoosePanel: (LiquidPlayerPanel) -> Void = { _ in }
    var panel: LiquidPlayerPanel = .cover
    /// Test hook: a volume model that does not touch the real output.
    var volume: PlayerVolumeModel?
    @State private var hovered = false
    /// Bumped when a private-window check answers, so a hidden song leaves the card at once.
    @State private var visibilityRevision = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var layout: LiquidPlayerSize { LiquidPlayerPolicy.layout(forHeight: height) }
    private var width: CGFloat { LiquidPlayerPolicy.width(forHeight: height) }
    private var radius: CGFloat {
        let t = (LiquidPlayerPolicy.clamp(height) - LiquidPlayerPolicy.minHeight)
            / (LiquidPlayerPolicy.size(for: .player).height - LiquidPlayerPolicy.minHeight)
        return 22 + 12 * min(1, max(0, t))
    }
    /// The song the island would show: hidden sources and private browser windows stay off the card.
    var track: NowPlayingTrack? {
        _ = visibilityRevision
        return model.visibleTrack
    }

    var body: some View {
        ZStack {
            background
            Group {
                if let track {
                    content(track)
                        .id(layout)
                        .transition(.blurReplace)
                } else {
                    Text("Not Playing").font(IslandFont.title).foregroundStyle(IslandInk.secondary)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: layout)
            closeButton
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
        .onHover { hovered = $0 }
        .trackSwipe(stretch: .constant(0), model: model)
        .preferredColorScheme(.dark)
        .onAppear { queue.refresh(for: track) }
        .onChange(of: track?.songKey) { _, _ in queue.refresh(for: track) }
        .onReceive(MediaVisibility.shared.changes) { visibilityRevision += 1 }
    }

    // MARK: Surface

    @ViewBuilder
    private var background: some View {
        let image = track?.artwork
        let fallback = ArtworkTint.color(for: image) ?? Color(red: 0.18, green: 0.18, blue: 0.22)
        ZStack {
            Color.black
            switch layout {
            case .mini:
                // A square thumbnail at the left (a wide video cover is cropped to it), melting into its blur.
                ArtworkExtensionView(image: image, anchor: .leading,
                                     region: { _ in Self.miniThumbnail },
                                     maxCrop: 0.5, fallback: fallback)
                LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.42)], startPoint: .leading, endPoint: .trailing)
            case .player:
                // The whole cover band behind the controls, darkened towards them.
                ArtworkExtensionView(image: image, anchor: .center, maxCrop: 1, fallback: fallback)
                LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.62), location: 0.55),
                                       .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
            case .expanded:
                ArtworkExtensionView(image: image, anchor: .top, featherFraction: Self.coverFeather, fallback: fallback,
                                     showsSharp: panel == .cover)
                if panel == .cover {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.42),
                                           .init(color: .black.opacity(0.42), location: 0.6), .init(color: .black.opacity(0.55), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    Color.black.opacity(0.38)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: panel)
        .allowsHitTesting(false)
    }

    private var closeButton: some View {
        VStack { HStack {
            if hovered {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white.opacity(0.9))
                        .frame(width: 18, height: 18).background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(IslandPressStyle(pressedScale: 0.85)).help("Return to the notch")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                Spacer()
            } else { Spacer() }
        }.padding(layout == .mini ? 4 : 10); Spacer() }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }

    @ViewBuilder
    private func content(_ track: NowPlayingTrack) -> some View {
        let controls = LiquidPlayerControls.visible(for: track.snapshot, lyricsEnabled: AppSettings.shared.lyricsEnabled)
        switch layout {
        case .mini: mini(track)
        case .player: player(track, controls: controls)
        case .expanded:
            LiquidExpandedCard(model: model, queue: queue, outputs: outputs, lyrics: lyrics, track: track, controls: controls,
                               height: height, panel: panel, onCycle: onCycle, onChoosePanel: onChoosePanel, volume: volume)
        }
    }

    /// The Expanded card fades its cover into the blur over a quarter of the cover's height: a wide
    /// video cover (YouTube Music) is short, and a thinner fade reads as an edge on so small a card.
    static let coverFeather: CGFloat = 0.25

    /// Mini's square cover, fixed to the Mini preset so a swipe through Mini does not rebuild the blur
    /// at every point of height.
    static let miniThumbnail = CGRect(x: 0, y: 0, width: LiquidPlayerPolicy.size(for: .mini).height,
                                      height: LiquidPlayerPolicy.size(for: .mini).height)

    /// The cover's colour for the played part of the scrubber; white when there is none.
    static func tint(for track: NowPlayingTrack) -> Color { ArtworkTint.color(for: track.artwork) ?? .white }

    // MARK: Mini

    private func mini(_ track: NowPlayingTrack) -> some View {
        HStack(spacing: 10) {
            // The cover itself is the thumbnail: it melts into its blur on the right.
            Color.clear.frame(width: LiquidPlayerPolicy.size(for: .mini).height - 10)
            PlayerTitleBlock(track: track, titleSize: 13, subtitleSize: 12, spacing: 1)
                .shadow(color: .black.opacity(0.3), radius: 4)
            PlayerGlyphButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", label: track.isPlaying ? "Pause" : "Play",
                              size: 17, frame: 30, action: model.playPause)
            PlayerGlyphButton(symbol: "forward.fill", label: "Next track", size: 14, frame: 28, bounce: true, action: model.next)
        }
        .padding(.trailing, 10)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: onCycle)
    }

    // MARK: Player

    /// The title needs clear room above it: while the card is dragged shorter than that, the title steps
    /// aside and the scrubber and transport stay, so text never sits against the top edge.
    private func player(_ track: NowPlayingTrack, controls: LiquidPlayerControls) -> some View {
        ViewThatFits(in: .vertical) {
            playerStack(track, controls: controls, showsTitle: true)
            playerStack(track, controls: controls, showsTitle: false)
        }
    }

    static let playerTitleClearance: CGFloat = 14

    private func playerStack(_ track: NowPlayingTrack, controls: LiquidPlayerControls, showsTitle: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: showsTitle ? Self.playerTitleClearance : 0)
            if showsTitle {
                HStack(alignment: .center, spacing: 8) {
                    PlayerTitleBlock(track: track, titleSize: 15, subtitleSize: 13, spacing: 1)
                        .shadow(color: .black.opacity(0.3), radius: 4)
                        .contentShape(Rectangle()).onTapGesture(perform: onCycle)
                    LiquidTitleActions(track: track, model: model, controls: controls, size: 26)
                }
            }
            LiquidScrubber(track: track, seek: model.seek, tint: Self.tint(for: track), barHeight: 4, textSize: 10)
                .padding(.top, 6)
            ZStack {
                PlayerTransport(track: track, model: model, glyph: 21, buttonFrame: 38, spacing: 50)
                HStack {
                    if controls.queue {
                        PlayerGlyphButton(symbol: "list.bullet", label: "Playing Next", size: 14, frame: 30, quiet: true) {
                            onChoosePanel(.queue)
                        }
                    }
                    Spacer()
                    LiquidOutputMenu(outputs: outputs, showsName: false, glyph: 15)
                }
            }
            .frame(height: 38)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
}
