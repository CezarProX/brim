import SwiftUI

/// The split player's right-hand lyrics: the island's rows (`LyricRow`) in a tall, left-aligned
/// column. The active line is large and bright, the rest dim and blur the farther they are, and the
/// column glides so the active line rests in the upper third. Words light up one by one when the
/// lyrics carry word timing; otherwise the whole line lights.
struct LockLyricsColumn: View {
    @ObservedObject var model: LyricsModel
    let track: NowPlayingTrack
    /// Test hook: pins the clock instead of following the track.
    var fixedTime: TimeInterval?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch model.state {
            case .ready(let lyrics): synced(lyrics)
            case .loading: note("Finding lyrics…", symbol: nil)
            case .none, .off, .unavailable: note("No lyrics for this song", symbol: "quote.bubble")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private func synced(_ lyrics: TimedLyrics) -> some View {
        let paused = fixedTime == nil && !track.isPlaying
        return GeometryReader { proxy in
            let fontSize = min(44, max(24, proxy.size.width * 0.075))
            TimelineView(.animation(minimumInterval: 0.05, paused: paused)) { context in
                let time = fixedTime ?? track.position(at: context.date)
                let active = lyrics.index(at: time, lookahead: 0.12)
                LyricsColumnLayout(position: LockLyricsScroll.position(lyrics: lyrics, time: time),
                                   spacing: fontSize * 0.7, anchor: LockSplitLayout.lyricsAnchor,
                                   cascade: reduceMotion ? 0 : 0.07) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { offset, line in
                        LyricRow(text: line.text, distance: active.map { offset - $0 },
                                 sweep: offset == active ? sweep(lyrics, offset, paused: paused) : nil,
                                 fontSize: fontSize, reduceMotion: reduceMotion, leading: true,
                                 maxBlur: 9, blursFarRows: true, inactiveScale: 0.8)
                            .equatable()
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0), value: active)
            }
            .id("\(lyrics.lines.first?.id ?? "")|\(lyrics.lines.count)")
            .clipped()
            .mask(fade)
        }
    }

    private func sweep(_ lyrics: TimedLyrics, _ offset: Int, paused: Bool) -> LyricSweep {
        LyricSweep(words: lyrics.lines[offset].words, start: lyrics.lines[offset].time,
                   end: lyrics.sweepEnd(at: offset), clock: fixedTime == nil ? track.clock : nil,
                   fixedTime: fixedTime, paused: paused)
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                               .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func note(_ text: LocalizedStringKey, symbol: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let symbol { Image(systemName: symbol).font(.system(size: 26, weight: .medium)) }
            else { ProgressView().controlSize(.regular) }
            Text(text).font(.system(size: 20, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.5))
        .padding(.top, 40)
    }
}

/// The songs after the playing one. A tap queues one next (the island's "Play next"); it never
/// opens a menu, so it works while the screen is locked.
struct LockQueueColumn: View {
    @ObservedObject var queue: PlayingNextModel
    let track: NowPlayingTrack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                if let next = queue.pendingNext { Text("Playing next: \(next.title)") } else { Text("Up next") }
            }
            .font(.system(size: 22, weight: .bold)).lineLimit(1)
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    ForEach(queue.items) { item in
                        row(item).transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.1), value: queue.items.map(\.id))
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 6)
    }

    private func row(_ item: QueueItem) -> some View {
        let isNext = queue.pendingNext?.id == item.id
        return Button { _ = queue.playNext(item, track: track) } label: {
            HStack(spacing: 14) {
                MusicArtworkView(image: queue.artwork[item.persistentID], cornerRadius: 8).frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                    Text(isNext ? L10n.tr("Plays next") : item.artist).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(isNext ? 0.95 : 0.6)).lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(isNext ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.98))
        .accessibilityLabel("Play \(item.title) next")
    }
}

/// The audio outputs, inline: a menu would open a window that is not part of the lock screen.
struct LockOutputColumn: View {
    @ObservedObject var outputs: AudioOutputModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Audio Output").font(.system(size: 22, weight: .bold))
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    ForEach(outputs.devices) { device in
                        Button { outputs.select(device) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: device.playerSymbol).font(.system(size: 20, weight: .semibold))
                                    .frame(width: 34)
                                Text(device.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                                Spacer(minLength: 8)
                                if outputs.selectedID == device.id { Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)) }
                            }
                            .padding(.vertical, 10).padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(outputs.selectedID == device.id ? 0.14 : 0),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandPressStyle(pressedScale: 0.98))
                    }
                    if outputs.devices.isEmpty {
                        Text("No audio outputs found").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 6)
        .onAppear { outputs.refresh() }
    }
}
