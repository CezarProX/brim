import SwiftUI

/// The tall floating card: title and artist with Favorite and "…", the scrubber with elapsed and
/// remaining time, previous / play-pause / next, volume, and a bottom row for Playing Next, the output
/// device and lyrics, all laid over the lower part of the cover. Everything is anchored to the bottom
/// and sized from the card, so a card mid-resize clips the cover, never a button.
/// Playing Next and lyrics take the cover's place over its blur.
struct LiquidExpandedCard: View {
    @ObservedObject var model: NowPlayingModel
    @ObservedObject var queue: PlayingNextModel
    @ObservedObject var outputs: AudioOutputModel
    var lyrics: LyricsModel
    let track: NowPlayingTrack
    let controls: LiquidPlayerControls
    let height: CGFloat
    let panel: LiquidPlayerPanel
    var onCycle: () -> Void
    var onChoosePanel: (LiquidPlayerPanel) -> Void
    var volume: PlayerVolumeModel?

    /// Height of the controls block under the cover (title row through bottom row).
    static let controlsHeight: CGFloat = 236

    var body: some View {
        if panel == .floatingLyrics { floatingLyrics } else { stack }
    }

    private var stack: some View {
        VStack(spacing: 0) {
            Group {
                switch panel {
                case .cover, .floatingLyrics:
                    Color.clear
                case .queue:
                    PlayingNextColumn(queue: queue, track: track, topInset: 18).padding(.leading, -6)
                case .lyrics:
                    // LyricsView lays out in a 600-point-wide space: scale it to the card, never let it widen it.
                    GeometryReader { proxy in
                        let scale = proxy.size.width / 600
                        LyricsView(model: lyrics, track: track, height: proxy.size.height / max(0.1, scale))
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 12).padding(.top, 14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            controlsBlock.frame(height: Self.controlsHeight)
        }
        .animation(.easeInOut(duration: 0.25), value: panel)
    }

    private var controlsBlock: some View {
        VStack(spacing: 0) {
            titleRow.frame(height: 46)
            LiquidScrubber(track: track, seek: model.seek, tint: LiquidPlayerView.tint(for: track)).padding(.top, 8)
            PlayerTransport(track: track, model: model, glyph: 25, buttonFrame: 46, spacing: 78).frame(height: 48).padding(.top, 6)
            LiquidVolumeRow(volume: volume ?? PlayerVolumeModel.liquidShared).padding(.top, 10)
            bottomRow.padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text(track.artist.isEmpty ? track.album : track.artist)
                    .font(.system(size: 16, weight: .regular)).foregroundStyle(.white.opacity(0.68)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).onTapGesture(perform: onCycle)
            .accessibilityElement(children: .combine)
            LiquidTitleActions(track: track, model: model, controls: controls, size: 30)
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 0) {
            if controls.queue {
                PlayerGlyphButton(symbol: "list.bullet", label: "Playing Next", size: 15, frame: 32, active: panel == .queue ? true : nil,
                                  quiet: true) {
                    onChoosePanel(panel == .queue ? .cover : .queue)
                }
            } else { Color.clear.frame(width: 32, height: 32) }
            Spacer(minLength: 6)
            LiquidOutputMenu(outputs: outputs)
            Spacer(minLength: 6)
            if controls.lyrics {
                PlayerGlyphButton(symbol: panel.isLyrics ? "quote.bubble.fill" : "quote.bubble", label: "Lyrics",
                                  size: 15, frame: 32, active: panel.isLyrics ? true : nil, quiet: true) {
                    onChoosePanel(panel.isLyrics ? .cover
                                  : LiquidPlayerPanel.lyricsPanel(floating: AppSettings.shared.mediaFloatingLyrics))
                }
            } else { Color.clear.frame(width: 32, height: 32) }
        }
    }

    /// Lyrics fill the card over the blurred cover; the controls sit on a bottom scrim.
    private var floatingLyrics: some View {
        let width = LiquidPlayerPolicy.size(for: .expanded).width
        let scale = width / 600
        return ZStack(alignment: .bottom) {
            LyricsView(model: lyrics, track: track, height: height / scale)
                .scaleEffect(scale).frame(width: width, height: height)
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .frame(height: 230).allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    PlayerArtwork(track: track, cornerRadius: 8).frame(width: 36, height: 36)
                    PlayerTitleBlock(track: track, titleSize: 14, subtitleSize: 12, spacing: 1)
                        .contentShape(Rectangle()).onTapGesture(perform: onCycle)
                }
                .padding(.horizontal, 20)
                LiquidScrubber(track: track, seek: model.seek, tint: LiquidPlayerView.tint(for: track))
                    .padding(.horizontal, 20).padding(.top, 6)
                PlayerTransport(track: track, model: model, glyph: 24, spacing: 62).frame(height: 44)
                bottomRow.padding(.horizontal, 18).padding(.bottom, 10)
            }
        }
    }
}

extension PlayerVolumeModel {
    /// One reader for the floating card, kept across size changes instead of re-reading on every morph.
    @MainActor static let liquidShared = PlayerVolumeModel()
}
