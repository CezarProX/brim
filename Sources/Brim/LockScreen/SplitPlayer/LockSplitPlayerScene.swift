import CoreImage
import SwiftUI

/// The fullscreen lock-screen player: the cover fills the left of the screen with the controls over a
/// dark gradient, lyrics (or the queue) run down the right, time and date sit top-right.
/// Nothing here opens a menu, popover or tooltip window: those are not part of the lock screen's
/// window space, so the output list and the queue are drawn inline.
@MainActor
struct LockSplitPlayerScene: View {
    let info: LockMediaInfo
    let actions: LockCardActions
    var now: Date?
    /// Test hook: pins the lyrics clock.
    var fixedTime: TimeInterval?
    var motionArtEnabled: Bool
    var clockDepthEnabled: Bool
    var close: () -> Void

    @ObservedObject private var lyrics: LyricsModel
    @ObservedObject private var queue: PlayingNextModel
    @ObservedObject private var outputs: AudioOutputModel
    @ObservedObject private var depth: ClockDepthModel
    @ObservedObject private var motion: MotionArtModel
    @State private var requested: LockSplitPanel
    @State private var cameFrom: LockSplitPanel = .lyrics
    /// The cover shrunk to a few dozen pixels and stretched back: a blur that costs nothing per frame.
    @State private var backdrop: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(info: LockMediaInfo, actions: LockCardActions, now: Date? = nil, fixedTime: TimeInterval? = nil,
         motionArtEnabled: Bool? = nil, clockDepthEnabled: Bool? = nil,
         lyrics: LyricsModel? = nil, queue: PlayingNextModel? = nil, outputs: AudioOutputModel? = nil,
         depth: ClockDepthModel? = nil, motion: MotionArtModel? = nil,
         initialPanel: LockSplitPanel = .lyrics, close: @escaping () -> Void = {}) {
        self.info = info
        self.actions = actions
        self.now = now
        self.fixedTime = fixedTime
        self.motionArtEnabled = motionArtEnabled ?? AppSettings.shared.lockScreenMotionArt
        self.clockDepthEnabled = clockDepthEnabled ?? AppSettings.shared.lockScreenClockDepth
        self.close = close
        _lyrics = ObservedObject(wrappedValue: lyrics ?? .shared)
        _queue = ObservedObject(wrappedValue: queue ?? .shared)
        _outputs = ObservedObject(wrappedValue: outputs ?? .shared)
        _depth = ObservedObject(wrappedValue: depth ?? .shared)
        _motion = ObservedObject(wrappedValue: motion ?? .shared)
        _requested = State(initialValue: initialPanel)
    }

    private var track: NowPlayingTrack { info.track }
    /// The song and whether its cover is there yet: YouTube Music's cover often arrives after the title
    /// (or drops out of one poll), and the cut-out and backdrop must be made when it shows up.
    private var artKey: String { track.songKey + (track.artwork == nil ? "·" : "#") }
    private var accent: Color { ArtworkTint.color(for: track.artwork) ?? .pink }
    private var hasQueue: Bool { QueueCapability.supportsQueue(track.snapshot.source) && !queue.items.isEmpty }
    private var hasLyrics: Bool {
        switch lyrics.state { case .ready, .loading: return true; default: return false }
    }
    private var panel: LockSplitPanel { LockSplitPanel.resolve(requested, hasQueue: hasQueue, hasLyrics: hasLyrics) }

    var body: some View {
        GeometryReader { proxy in
            let layout = LockSplitLayout(size: proxy.size)
            ZStack(alignment: .topLeading) {
                background(layout)
                LockSplitArtwork(track: track, layout: layout, now: now, depth: depth.cutout, videoURL: motion.videoURL,
                                 layers: layers(layout))
                    .frame(width: layout.artwork.width, height: layout.artwork.height)
                    .mask(artworkEdge)
                    .position(x: layout.artwork.midX, y: layout.artwork.midY)
                bottomGradient.mask(artworkEdge).frame(width: layout.artwork.width, height: layout.artwork.height)
                    .position(x: layout.artwork.midX, y: layout.artwork.midY).allowsHitTesting(false)
                controls.placed(layout.controls)
                outputButton.placed(layout.outputButton)
                column.placed(layout.lyrics)
                clock.placed(layout.clock)
                if LockSplitPanel.showsToggle(hasQueue: hasQueue) { togglePill.placed(layout.toggle) }
                closeButton.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background(Color.black.ignoresSafeArea())
        .onAppear(perform: prepare)
        .onChange(of: track.songKey) { _, _ in
            backdrop = nil
            prepare()
        }
        .onChange(of: artKey) { _, _ in if clockDepthEnabled { depth.prepare(image: track.artwork, key: artKey) } }
        // A read that came back empty or failed asks again, so a queue that was not on screen yet fills in.
        // A task, not a timer stored in the view: the view is rebuilt on every playback sample.
        .task(id: track.songKey) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                queue.refresh(for: track)
            }
        }
        .task(id: artKey) { if let made = LockBackdrop.make(from: track.artwork) { backdrop = made } }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: panel)
    }

    private func layers(_ layout: LockSplitLayout) -> LockSplitLayers {
        LockSplitLayers.plan(motionArt: motionArtEnabled, hasVideo: motion.videoURL != nil,
                             clockDepth: clockDepthEnabled, hasMask: depth.cutout != nil,
                             clockVisibility: clockVisibility(layout), reduceMotion: reduceMotion)
    }

    /// How much of the big clock's box the subject leaves visible; 1 with no cut-out.
    private func clockVisibility(_ layout: LockSplitLayout) -> Double {
        guard let cutout = depth.cutout else { return 1 }
        return cutout.visibleShare(of: layout.depthClock, in: layout.artwork.size)
    }

    private func prepare() {
        queue.refresh(for: track, force: true)
        motion.prepare(track: track, enabled: motionArtEnabled)
        if clockDepthEnabled { depth.prepare(image: track.artwork, key: artKey) }
    }

    // MARK: Background and edges

    /// Blurred, darkened cover with a tint-coloured glow. No materials: they do not survive offscreen
    /// rendering and look different over the login window.
    private func background(_ layout: LockSplitLayout) -> some View {
        ZStack {
            Color.black
            if let image = backdrop ?? track.artwork {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: layout.size.width, height: layout.size.height)
                    .blur(radius: 10).saturation(1.35).scaleEffect(1.2).clipped()
            } else {
                LinearGradient(colors: [accent, .black], startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            RadialGradient(colors: [accent.opacity(0.55), .clear], center: .topTrailing, startRadius: 0,
                           endRadius: layout.size.width * 0.5)
            RadialGradient(colors: [accent.opacity(0.4), .clear], center: .bottomTrailing, startRadius: 0,
                           endRadius: layout.size.width * 0.42)
            LinearGradient(colors: [.black.opacity(0.58), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .clipped()
    }

    /// The cover melts into the right-hand column instead of ending on a hard edge.
    private var artworkEdge: some View {
        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8),
                               .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
    }

    private var bottomGradient: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0.36), .init(color: .black.opacity(0.55), location: 0.66),
                               .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            titleRow
            PlayerScrubber(track: track, seek: { position, _ in actions.seek?(position) }, barHeight: 5, textSize: 12)
            transport
            PlayerVolumeSlider().frame(height: 22)
        }
        .shadow(color: .black.opacity(0.45), radius: 8)
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.system(size: 24, weight: .bold)).lineLimit(1)
                Text(track.artist.isEmpty ? track.album : track.artist)
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let favorite = track.snapshot.isFavorite {
                PlayerGlyphButton(symbol: favorite ? "star.fill" : "star", label: favorite ? "Remove from favorites" : "Add to favorites",
                                  size: 18, frame: 36, bounce: true, action: { actions.toggleFavorite?() })
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            if let shuffling = track.snapshot.isShuffling {
                PlayerGlyphButton(symbol: "shuffle", label: shuffling ? "Turn Shuffle Off" : "Turn Shuffle On", size: 17,
                                  frame: 44, active: shuffling, bounce: true, action: { actions.toggleShuffle?() })
            } else { Color.clear.frame(width: 44, height: 44) }
            Spacer(minLength: 0)
            HStack(spacing: 30) {
                PlayerGlyphButton(symbol: "backward.fill", label: "Previous", size: 30, frame: 56, bounce: true, action: actions.previous)
                PlayerGlyphButton(symbol: track.isPlaying ? "pause.fill" : "play.fill",
                                  label: track.isPlaying ? "Pause" : "Play", size: 38, frame: 64, action: actions.playPause)
                PlayerGlyphButton(symbol: "forward.fill", label: "Next", size: 30, frame: 56, bounce: true, action: actions.next)
            }
            Spacer(minLength: 0)
            if let mode = track.snapshot.repeatMode {
                PlayerGlyphButton(symbol: mode.symbol, label: mode.title, size: 17, frame: 44, active: mode.isActive,
                                  bounce: true, action: { actions.cycleRepeat?() })
            } else { Color.clear.frame(width: 44, height: 44) }
        }
    }

    private var outputButton: some View {
        Button {
            if panel == .output { requested = cameFrom } else { cameFrom = panel; requested = .output }
        } label: {
            Image(systemName: outputs.selectedDevice?.playerSymbol ?? "laptopcomputer")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(panel == .output ? 1 : 0.85))
                .frame(width: 40, height: 40)
                .background(.white.opacity(panel == .output ? 0.3 : 0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.9))
        .accessibilityLabel("Audio Output")
    }

    // MARK: Right side

    @ViewBuilder private var column: some View {
        switch panel {
        case .lyrics: LockLyricsColumn(model: lyrics, track: track, fixedTime: fixedTime)
        case .queue: LockQueueColumn(queue: queue, track: track)
        case .output: LockOutputColumn(outputs: outputs)
        }
    }

    private var clock: some View {
        TimelineView(.everyMinute) { context in
            let date = now ?? context.date
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Text(date.formatted(date: .omitted, time: .shortened)).font(.system(size: 22, weight: .bold)).monospacedDigit()
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 6)
    }

    /// Lyrics | queue. Shown only when there is a queue.
    private var togglePill: some View {
        HStack(spacing: 0) {
            pillButton("quote.bubble.fill", label: "Lyrics", selected: panel == .lyrics) { requested = .lyrics }
            pillButton("list.bullet", label: "Up next", selected: panel == .queue) { requested = .queue }
        }
        .padding(3)
        .background(.white.opacity(0.16), in: Capsule())
    }

    private func pillButton(_ symbol: String, label: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? Color.black : .white.opacity(0.8))
                .frame(width: 40, height: 28)
                .background(selected ? Color.white : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.92))
        .accessibilityLabel(label)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32).background(.black.opacity(0.35), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.7) }
        }
        .buttonStyle(IslandPressStyle(pressedScale: 0.9))
        .accessibilityLabel("Close artwork")
        .padding(18)
    }
}

/// The left side: motion video, or the cover drifting slowly; with Clock Depth the big time sits
/// between the cover and the subject cut out of it. Cover, clock and cut-out share one transform so
/// they never drift apart.
struct LockSplitArtwork: View {
    let track: NowPlayingTrack
    let layout: LockSplitLayout
    var now: Date?
    var depth: ClockDepthCutout?
    var videoURL: URL?
    let layers: LockSplitLayers

    var body: some View {
        ZStack {
            // The still cover stays underneath: a stream that is slow or fails leaves the cover, not a hole.
            still.kenBurns(active: layers.drift && !layers.video && track.isPlaying && track.artwork != nil, seed: track.songKey)
            if layers.video, let videoURL {
                LoopingVideoView(url: videoURL, playing: track.isPlaying).id(videoURL)
            }
        }
        .frame(width: layout.artwork.width, height: layout.artwork.height)
        .clipped()
    }

    private var still: some View {
        ZStack {
            if let image = track.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: layout.artwork.width, height: layout.artwork.height).clipped()
            } else {
                LinearGradient(colors: [(ArtworkTint.color(for: nil) ?? .pink).opacity(0.8), .black],
                               startPoint: .top, endPoint: .bottom)
                    .overlay { Image(systemName: "music.note").font(.system(size: layout.artwork.width * 0.2, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8)) }
            }
            if layers.depthClock, let depth {
                depthClock.placed(layout.depthClock)
                Image(decorative: depth.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: layout.artwork.width, height: layout.artwork.height).clipped()
            }
        }
        .frame(width: layout.artwork.width, height: layout.artwork.height)
    }

    private var depthClock: some View {
        // Five heavy digits and a colon are about 2.8 em wide; size from the box so nothing is cut.
        let size = min(layout.depthClock.height * 0.95, layout.depthClock.width / 3.0)
        return TimelineView(.everyMinute) { context in
            Text((now ?? context.date).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()))
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: layout.depthClock.width, height: layout.depthClock.height)
        }
    }
}

private extension View {
    /// Puts the view in `rect`, whose origin is the top-left of the scene.
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

/// A heavily blurred stand-in for the cover: shrunk to a few dozen pixels, blurred once more, then
/// stretched back with Lanczos so the result is smooth (no blocks) and needs no live blur filter.
enum LockBackdrop {
    static let side = 40
    static let output = 320

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func make(from image: NSImage?) -> NSImage? {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil), let small = shrink(cg, side: side)
        else { return nil }
        let source = CIImage(cgImage: small)
        let extent = source.extent
        guard let blur = CIFilter(name: "CIGaussianBlur", parameters: [
                kCIInputImageKey: source.clampedToExtent(), kCIInputRadiusKey: 1.5]),
              let blurred = blur.outputImage?.cropped(to: extent),
              let scale = CIFilter(name: "CILanczosScaleTransform", parameters: [
                kCIInputImageKey: blurred, kCIInputScaleKey: CGFloat(output) / CGFloat(side), kCIInputAspectRatioKey: 1.0]),
              let stretched = scale.outputImage,
              let result = context.createCGImage(stretched, from: CGRect(x: 0, y: 0, width: output, height: output))
        else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: output, height: output))
    }

    private static func shrink(_ image: CGImage, side: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}
