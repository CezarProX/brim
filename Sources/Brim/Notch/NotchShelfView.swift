import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Every display uses an edge-attached notch with rounded bottom corners.
struct NotchSurfaceShape: Shape {
  var expansion: CGFloat
  var floating = false
  /// Height of the closed notch; the closed radii are derived from it.
  var closedHeight: CGFloat = 32

  var animatableData: CGFloat {
    get { expansion }
    set { expansion = newValue }
  }

  func path(in rect: CGRect) -> Path {
    if floating {
      // Island corners: closed radius 18, open 44.
      let radius = min(rect.height / 2, 18 + max(0, min(1, expansion)) * 26)
      return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
    let t = max(0, min(1, expansion))
    // Closed radii: top clamp(round(0.24h), 8, 10), bottom clamp(round(0.32h), 11, 13); open shelf bottom 40.
    let closedTop = min(10, max(8, (0.24 * closedHeight).rounded()))
    let closedBottom = min(13, max(11, (0.32 * closedHeight).rounded()))
    let shoulder = closedTop + t * (12 - closedTop)
    let radius = min(rect.height / 2, closedBottom + t * (40 - closedBottom))
    let left = rect.minX + shoulder
    let right = rect.maxX - shoulder
    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    path.addQuadCurve(
      to: CGPoint(x: right, y: rect.minY + shoulder), control: CGPoint(x: right, y: rect.minY))
    path.addLine(to: CGPoint(x: right, y: rect.maxY - radius))
    path.addQuadCurve(
      to: CGPoint(x: right - radius, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
    path.addLine(to: CGPoint(x: left + radius, y: rect.maxY))
    path.addQuadCurve(
      to: CGPoint(x: left, y: rect.maxY - radius), control: CGPoint(x: left, y: rect.maxY))
    path.addLine(to: CGPoint(x: left, y: rect.minY + shoulder))
    path.addQuadCurve(
      to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
    path.closeSubpath()
    return path
  }
}

@MainActor
struct NotchShelfView: View {
  @ObservedObject var presentation: NotchPresentation
  @ObservedObject var store: ShelfStore
  @ObservedObject var nowPlaying: NowPlayingModel = .shared
  @ObservedObject var calls: CallActivityModel = .shared
  @ObservedObject var recording: ScreenRecordingModel = .shared
  @ObservedObject var timers: NativeTimerModel = .shared
  @ObservedObject var extensions: ActivityCenter = .shared
  var outputs: AudioOutputModel = .shared
  @ObservedObject var tray: FileTrayStore = .shared
  @ObservedObject var homeWidgets: HomeWidgetStore = .shared
  @ObservedObject var notifications: NotificationHUDModel = .shared
  @ObservedObject var glances: IslandGlanceModel = .shared
  @ObservedObject var theme: IslandTheme = .shared
  @ObservedObject var updater: AppUpdater = .shared
  var weather: WeatherStore = .shared
  var playingNext: PlayingNextModel = .shared
  /// Files picked when the Tray first shows (render tests use it; the island starts with none).
  var initialTraySelection: Set<UUID> = []
  /// The Clipboard page's history; nil is the real one (the first-run tour passes samples).
  var clipboard: ClipboardStore?
  private var glass: Bool { theme.effectiveSurface.usesGlass }
  @State private var dropTargeted = false
  /// Playing Next column beside the Home player (open by default).
  @State var musicQueueOpen = true
  @State var musicLyricsOpen = false
  /// What the open Transform panel asked for; nil while it is closed.
  @State var transformPanelHeight: CGFloat?
  /// The Agents hub's measured height while it is on screen (see AgentsHubHeightKey).
  @State var agentsHubHeight: CGFloat?
  @Namespace var activityNamespace
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Environment(\.islandBackdropSnapshot) private var backdropSnapshot
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var activities: IslandActivities {
    IslandActivities(
      recording: recording.activeRecording != nil, call: calls.activeCall != nil,
      music: nowPlaying.isInIsland() && !presentation.mediaHidden, timer: timers.activeTimer != nil,
      agentNeedsInput: extensions.coding.sessions.contains { $0.needsAttention && $0.isLive() },
      additional: extensions.activeKinds.filter { !presentation.hudElsewhere || $0 != .system },
      leader: presentation.leader)
  }

  /// What the closed island shows: see `CompactRoute` for the priority order.
  private var route: CompactRoute {
    CompactRoute.resolve(
      activities: activities, flash: presentation.hudElsewhere ? nil : extensions.flashes.current,
      hasNotification: notifications.current != nil)
  }

  var isNotificationOpen: Bool { presentation.expandedForNotification && notifications.current != nil }

  /// What the compact notification prints beside its icon; the closed island is sized from it.
  private var notificationLabelWidth: CGFloat {
    guard let item = notifications.current else { return 0 }
    return NotificationCompactView.labelWidth(
      item, overflow: notifications.overflow, floating: presentation.geometry.isFloating)
  }

  /// Song text beside the compact artwork, where Settings allows one (notch: "Notch track title";
  /// notchless: Keep song / artist name visible). Hidden while a second activity shares the notch.
  private var compactTitle: String? {
    guard route == .activity(.music), activities.secondary == nil, let track = nowPlaying.track else { return nil }
    return CompactTitlePolicy.text(
      hasNotch: !presentation.geometry.isFloating, title: track.title, artist: track.artist, settings: .shared)
  }
  var selectedActivity: IslandActivity? {
    activities.selected(presentation.selectedActivity)
  }
  /// What the island shows right now; the bubbles carry everything else.
  private var islandOwner: IslandActivity? {
    activities.islandOwner(expanded: presentation.isExpanded, selected: presentation.selectedActivity,
                           showingMusic: presentation.isShowingMusic)
  }
  private var visibleCompanion: IslandActivity? {
    presentation.isExpanded ? nil : activities.companion(to: islandOwner)
  }
  /// The activities riding in bubbles beside the closed island, best first. The open card swallows
  /// them (see `NotchPresentation.bubblesShowing`).
  private var visibleCompanions: [IslandActivity] {
    presentation.isExpanded ? [] : activities.companions(to: islandOwner)
  }

  /// Compute the visible size from this render's selected content. Published hover
  /// geometry catches up through observers, but must never size an initial frame
  /// using the previous card's layout.
  var layoutGeometry: NotchGeometry {
    var geometry = presentation.geometry
    // The music player card sizes itself through preferredWidth / utilityContentHeight.
    geometry.compactMusicLayout = false
    geometry.compactStatusLayout = isStatusHome
    geometry.utilityContentHeight = utilityContentHeight
    geometry.preferredWidth = preferredWidth
    geometry.musicSummaryHeight = 0
    geometry.route = route
    geometry.glanceLeft = glances.reservedWidth(.left)
    geometry.glanceRight = glances.reservedWidth(.right)
    geometry.compactTitleWidth = compactTitle == nil ? 0 : 96
    geometry.compactLabelWidth = notificationLabelWidth
    geometry.notificationBodyHeight = isNotificationOpen ? notifications.cardBodyHeight : nil
    return geometry
  }

  var body: some View {
    let geometry = layoutGeometry
    let expanded = presentation.isExpanded
    let target = stageTarget(geometry)
    VStack(spacing: IslandNavigationLayout.gap) {
      shell(geometry: geometry, target: target)
      IslandChromePresence(
        stage: presentation.stage, fallback: .resting(target), drop: 14,
        enabled: !isDropMode && !isNotificationOpen && geometry.showsNavigation
      ) {
        IslandNavigationCapsule(
          page: page, trayCount: tray.items.count, unreadCount: notifications.inbox.unreadTotal,
          pages: visiblePages,
          favorites: geometry.tuning.favorites, highlight: theme.highlight,
          updateAvailable: updater.availableVersion != nil, onUpdate: openUpdateDialog,
          openFavorite: openWidget, select: setPage) { optionsMenu }
          .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            presentation.capsuleFrameInWindow = frame
            if abs((presentation.geometry.navigationWidth ?? 0) - frame.width) > 0.5 {
              presentation.geometry.navigationWidth = frame.width
            }
          }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .foregroundStyle(.white)
    // Plain state changes: the new height reaches the stage's target and the engine alone moves the
    // shell. Under a SwiftUI animation the page's own frames animated on a second clock against it.
    .onPreferenceChange(TransformPanelHeightKey.self) { height in
      withoutAnimation { transformPanelHeight = height }
    }
    .onPreferenceChange(AgentsHubHeightKey.self) { height in
      guard abs((height ?? 0) - (agentsHubHeight ?? 0)) > 3 else { return }
      withoutAnimation { agentsHubHeight = height }
    }
    .onDrop(of: FileDropLoader.types, isTargeted: $dropTargeted) { providers in
      let placement = AppSettings.shared.trayPlacement
      switch TrayRouting.islandDrop(placement) {
      case .notchTray:
        guard tray.drop(providers) else { return false }
      case .floatingTray:
        guard FileDropLoader.load(providers, completion: { FloatingBasketController.shared.receive($0) })
        else { return false }
      }
      ShellHaptics.tick()
      if TrayRouting.opensIslandAfterDrop(placement: placement, openAfterDrop: AppSettings.shared.trayOpenAfterDrop) {
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
          presentation.navigate(to: .showing(.tray))
        }
      }
      return true
    }
    .preferredColorScheme(.dark)
    .tint(theme.highlight)
    .onAppear { presentation.stepPage = { stepPage($0) } }
    .onChange(of: activities, initial: true) { _, next in
      presentation.updateActivities(next, route: route)
    }
    .onChange(of: route, initial: true) { _, next in
      presentation.updateActivities(activities, route: next)
    }
    .onChange(of: glances.reservedWidth(.left), initial: true) { _, width in
      if presentation.geometry.glanceLeft != width { presentation.geometry.glanceLeft = width }
    }
    .onChange(of: glances.reservedWidth(.right), initial: true) { _, width in
      if presentation.geometry.glanceRight != width { presentation.geometry.glanceRight = width }
    }
    .onChange(of: layoutGeometry.compactTitleWidth, initial: true) { _, width in
      if presentation.geometry.compactTitleWidth != width { presentation.geometry.compactTitleWidth = width }
    }
    .onChange(of: notificationLabelWidth, initial: true) { _, width in
      if presentation.geometry.compactLabelWidth != width { presentation.geometry.compactLabelWidth = width }
    }
    .onChange(of: layoutGeometry.notificationBodyHeight, initial: true) { _, height in
      if presentation.geometry.notificationBodyHeight != height { presentation.geometry.notificationBodyHeight = height }
    }
    .onChange(of: visibleCompanion, initial: true) { _, companion in
      if presentation.geometry.secondaryActivity != companion { presentation.geometry.secondaryActivity = companion }
    }
    .onChange(of: visibleCompanions, initial: true) { _, companions in
      presentation.setBubbles(companions, route: route)
    }
    // The single entry point of every transition: the target derived from the state, whoever
    // changed it. The first one (and Reduce Motion's) lands at once or crossfades.
    .onChange(of: target, initial: true) { _, next in
      presentation.stage.transition(to: next, animated: true, reduceMotion: reduceMotion)
    }
    // Once open, the pages' thumbnails load off the main thread, so a page change does not stall on them.
    .onChange(of: presentation.isExpanded) { _, open in
      guard open else { return }
      store.prewarmThumbnails()
      (clipboard ?? DemoController.clipboardOverride ?? .shared).prewarmThumbnails()
      buildWarmPages(after: 0.6 * AppSettings.shared.shellAnimationSpeed.durationScale, spacing: 0.25, stillOnly: false)
    }
    // The still pages are built once, a few seconds after launch while the island sits closed, and
    // stay mounted: an open finds them ready.
    .task {
      store.prewarmThumbnails()
      (clipboard ?? DemoController.clipboardOverride ?? .shared).prewarmThumbnails()
      buildWarmPages(after: 4, spacing: 0.5, stillOnly: true)
    }
    .onChange(of: isMusicHome, initial: true) { _, _ in
      if presentation.geometry.compactMusicLayout { presentation.geometry.compactMusicLayout = false }
    }

    .onChange(of: isStatusHome, initial: true) { _, statusHome in
      if presentation.geometry.compactStatusLayout != statusHome { presentation.geometry.compactStatusLayout = statusHome }
    }
    .onChange(of: presentation.isPresentingAudioOutputs) { _, visible in
      if presentation.geometry.audioDrawerExpanded != visible { presentation.geometry.audioDrawerExpanded = visible }
    }
    .onChange(of: preferredWidth, initial: true) { _, width in
      if presentation.geometry.preferredWidth != width { presentation.geometry.preferredWidth = width }
    }
    .onChange(of: utilityContentHeight, initial: true) { _, height in
      if presentation.geometry.utilityContentHeight != height { presentation.geometry.utilityContentHeight = height }
      if presentation.geometry.musicSummaryHeight != 0 { presentation.geometry.musicSummaryHeight = 0 }
    }
    .confirmationDialog(
      "Clear recent screenshots?", isPresented: $presentation.isPresentingConfirmation
    ) {
      Button("Clear Screenshots", role: .destructive) { store.clear() }
    } message: {
      Text("This removes Brim’s cached copies. Files you saved elsewhere are kept.")
    }
  }

  /// A state change no surrounding SwiftUI animation may pick up (the toggle that changed the
  /// content was animated): the engine moves the shell, nothing else may move the page's frames.
  private func withoutAnimation(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
  }

  /// Where the stage is going, from the island's state now. `IslandStage` gets it from one place,
  /// `body`'s onChange, whatever changed the state (the controller, a tab, the demo, a test).
  func stageTarget(_ geometry: NotchGeometry) -> IslandStageTarget {
    let expanded = presentation.isExpanded
    let outline = IslandOutline(
      size: geometry.shellSize(expanded: expanded), expansion: shapeExpansion(expanded, geometry),
      offsetX: expanded ? 0 : geometry.collapsedMainOffset)
    guard expanded else { return IslandStageTarget(open: false, slot: .compact, outline: outline) }
    return IslandStageTarget(
      open: true, slot: currentOpenSlot, outline: outline,
      layout: IslandSlotLayout(natural: geometry.naturalExpandedSize, scale: geometry.effectiveOpenScale,
                               size: geometry.expandedSize, insets: contentInsets(geometry)))
  }

  private func shell(geometry: NotchGeometry, target: IslandStageTarget) -> some View {
    let stage = presentation.stage
    let clock = stage.clock
    let fallback = IslandStageFrame.resting(target)
    let expanded = presentation.isExpanded
    let floating = geometry.isFloating
    let closedHeight = geometry.notchHeight
    // Live, the glass is drawn outside the clip (IslandShellGlass); render tests blur a wallpaper
    // snapshot in SwiftUI, which the clip handles.
    let materialOutside = backdropSnapshot == nil
    let materialUp = expanded || ShellMaterialPolicy.showsInMotion(
      ShellMaterialPolicy.kind(hasLiquidGlass: GlassSupport.hasLiquidGlass, reduceTransparency: reduceTransparency))
    return ZStack(alignment: .top) {
      DynamicGlassShellBackdrop(
        // One backdrop for both states: it turns itself solid black when closed.
        style: theme.effectiveSurface,
        level: theme.glassLevel, tinted: theme.tinted, expanded: expanded,
        solidHeight: floating ? 0 : (max(geometry.notchHeight, 12) + 6) * geometry.effectiveOpenScale,
        clarity: theme.clarity, light: theme.usesLightGlass, windowTint: theme.windowTint,
        drawsMaterial: !materialOutside, settled: materialUp, stageClock: clock, stageFallback: fallback)
      // Only the in-clip material reads the mask (render tests); live it is drawn outside the clip.
      .modifier(IslandStageGlassMask(clock: clock, fallback: fallback, floating: floating,
                                     closedHeight: closedHeight, enabled: !materialOutside))
      // Every slot showing, each at its own final layout, faded and blurred by the engine.
      IslandStageSlots(stage: stage, fallback: fallback) { slot in
        AnyView(slotView(slot, geometry: geometry, target: target))
      }
    }
    // Frame and clip: the engine's in-flight outline, the same value the glass reads.
    .modifier(IslandStageOutline(clock: clock, fallback: fallback, floating: floating, closedHeight: closedHeight))
    .background(alignment: .top) {
      if materialOutside {
        IslandShellGlass(
          style: theme.effectiveSurface, tinted: theme.tinted, clarity: theme.clarity, light: theme.usesLightGlass,
          expanded: expanded, canvas: geometry.hostingFrame.size, settled: expanded)
        .modifier(IslandStageGlassMask(clock: clock, fallback: fallback, floating: floating, closedHeight: closedHeight))
      }
    }
    .background { IslandStageClockHost(stage: stage).frame(width: 1, height: 1) }
    .overlay {
      if glass {
        // The bottom lip where the glass meets the wallpaper, on the in-flight outline.
        IslandStageRim(clock: clock, fallback: fallback, floating: floating, closedHeight: closedHeight)
      }
      if geometry.isSimulatedNotch && !(expanded && glass) {
        // External displays have no physical cutout and often use a
        // black menu bar. A hairline edge keeps the attached notch
        // visible without turning it back into a floating capsule.
        IslandStageEdgeBox(clock: clock, fallback: fallback) { outline in
          NotchSurfaceShape(expansion: outline.expansion, floating: false)
            .stroke(.white.opacity(expanded ? 0.08 : 0.14), lineWidth: 0.75)
        }
      }
    }
    // Behind the shell, so a bubble splits out from under the island's edge and merges back under it.
    // On the in-flight outline's corners, not the layout box's.
    .background {
      Color.clear
        .background(alignment: .topLeading) { bubble(.leading, geometry: geometry) }
        .background(alignment: .topTrailing) { bubble(.trailing, geometry: geometry) }
        .modifier(IslandStageEdgeFrame(clock: clock, fallback: fallback))
    }
    // Furthest back, so the bubbles beside the open card are not under its blur. An AppKit blur that
    // cannot fade: it mounts once the card has opened and goes as a close starts.
    .background(alignment: .top) {
      if theme.showsProgressiveBlur {
        IslandOpenChromeGate(clock: clock, fallback: fallback) { outline in
          ProgressiveBlurHalo(size: outline.size, floating: floating)
        }
      }
    }
    .overlay(alignment: .top) { if !expanded { pillGlances(geometry) } }
    .modifier(IslandStageOffset(clock: clock, fallback: fallback))
    // Bubbles and the compact row's own swaps still ride these springs (not the stage's: see
    // IslandStage); the shell's outline does not, it is the engine's.
    .animation(NotchMotion.expansion(true, reduceMotion: reduceMotion), value: presentation.bubbles)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: activities)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: route)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: glances.reservedWidth(.left) + glances.reservedWidth(.right))
    .animation(NotchMotion.expansion(presentation.geometry.hudHovered, reduceMotion: reduceMotion), value: presentation.geometry.hudHovered)
  }

  /// Builds the main pages hidden, one at a time, so neither an open nor a page change pays a
  /// page's build cost. A build stalls the main thread for a few frames, so none starts while the
  /// island is moving. A page already built at the same layout is left alone, so calling this on
  /// every open costs nothing; it only rebuilds what a geometry change invalidated.
  private func buildWarmPages(after delay: Double, spacing: Double, stillOnly: Bool) {
    let presentation = presentation
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(delay))
      for page in warmPages where page.still || !stillOnly {
        while presentation.stage.isMoving { try? await Task.sleep(for: .milliseconds(50)) }
        // A page that animates is only built while the island is open.
        guard page.still || presentation.isExpanded else { continue }
        if presentation.stage.warm(page.slot, layout: page.layout, keepWhileClosed: page.still) {
          try? await Task.sleep(for: .seconds(spacing))
        }
      }
    }
  }

  /// One slot of the stage. Open slots are laid out at their own final size, anchored top-centre, so
  /// the moving outline reveals them; a slot that is leaving keeps the layout it was shown with.
  @ViewBuilder
  private func slotView(_ slot: IslandSlot, geometry: NotchGeometry, target: IslandStageTarget) -> some View {
    switch slot {
    case .compact:
      // The compact row rides the island's real edges (its glyphs sit at the pill's ends), so it is
      // laid out at the in-flight outline; it is small, unlike the pages.
      compactContent.modifier(IslandStageEdgeFrame(clock: presentation.stage.clock, fallback: .resting(target)))
    case .page, .card:
      let layout = (slot == target.slot ? target.layout : nil) ?? presentation.stage.layout(for: slot)
        ?? IslandSlotLayout(natural: geometry.naturalExpandedSize, scale: geometry.effectiveOpenScale,
                            size: geometry.expandedSize, insets: contentInsets(geometry))
      openContent(slot)
        .padding(layout.insets)
        .frame(width: layout.natural.width, height: layout.natural.height, alignment: .top)
        .scaleEffect(layout.scale, anchor: .top)
        .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
        .offset(x: slot == target.slot ? presentation.pageDrag : 0)
    }
  }

  /// An open slot's content. No transition or animation of its own: the stage shows and hides it.
  @ViewBuilder
  private func openContent(_ slot: IslandSlot) -> some View {
    switch slot {
    case .card(.notification):
      NotificationHUDHost(model: notifications)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    case .card(.convert):
      ConvertCard(urls: presentation.convertURLs) {
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) { presentation.convertURLs = [] }
      }
    case .card(.localSend):
      LocalSendView(model: .shared, files: presentation.localSendURLs) {
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) { presentation.localSendURLs = [] }
      }
    case .card(.dropTargets):
      QuickActionTilesRow(transform: { urls in
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
          presentation.isShowingDropTargets = false
          presentation.convertURLs = urls
        }
      }, uninstall: presentation.dropOffersUninstall)
    case .page(let key):
      pageContent(for: key)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    case .compact:
      EmptyView()
    }
  }

  @ViewBuilder
  var optionsMenu: some View {
    Button("Take a screenshot") { CaptureCoordinator.shared.startCapture() }
    Button("Customize Home…") {
      withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
        // Not setPage: on Home that would flip between the player and the widgets.
        if page != .home || presentation.selectedActivity != nil { presentation.navigate(to: .showing(.home)) }
        homeWidgets.isEditing = true
      }
    }
    if activities.available.count > 1 {
      Menu("Live activities") {
        ForEach(activities.available, id: \.self) { activity in
          Button {
            selectActivity(activity)
          } label: {
            Label(activity.title, systemImage: activity.symbol)
          }
        }
      }
    }
    Button("Take the Island Tour") { IslandTourController.shared.start() }
    Divider()
    Button(action: openUpdateDialog) {
      Label(updater.availableVersion.map { L10n.tr("Update to %@", $0) } ?? L10n.tr("Check for Updates"),
            systemImage: "arrow.down.circle")
    }
    .disabled(updater.isChecking)
    Button("Settings…") {
      NotchShelfController.shared.dismissShelf()
      SettingsWindowController.shared.show()
    }
    Button("Clear Screenshots…", role: .destructive) {
      presentation.isPresentingConfirmation = true
    }
    .disabled(store.entries.isEmpty)
  }

  private func openUpdateDialog() {
    NotchShelfController.shared.dismissShelf()
    updater.checkInteractively()
  }

  /// The shape's corner/shoulder blend: open, or part-way for the HUD card so it reads as a card.
  private func shapeExpansion(_ expanded: Bool, _ geometry: NotchGeometry) -> CGFloat {
    if expanded { return 1 }
    // HUD card bottom radius 28: (28 - 11) / (40 - 11). On the pill, corner 26: (26 - 18) / 26.
    guard route.isHUD && geometry.hudHovered else { return 0 }
    return geometry.isFloating ? 0.31 : 0.586
  }

  private var compactContent: some View {
    let geometry = layoutGeometry
    return Group {
      switch route {
      case .hud(let flash):
        hudContent(flash, geometry)
      case .notification:
        if let item = notifications.current {
          NotificationCompactView(
            content: item, overflow: notifications.overflow, notchWidth: geometry.isFloating ? 0 : geometry.notchWidth,
            wing: geometry.isFloating ? 0 : (geometry.collapsedSize.width - geometry.notchWidth) / 2,
            shoulder: geometry.closedShoulder)
            .id(item.id)
            .transition(.blurReplace)
        }
      case .idle:
        glanceWings(geometry)
      case .activity:
        // A new owner swaps the row out whole: the old activity blurs away before the new one arrives.
        activityRow(geometry)
          .id(activities.primary)
          .transition(.islandMorphCompact)
      }
    }
    .frame(width: geometry.collapsedSize.width, height: geometry.collapsedSize.height,
           alignment: route.isHUD ? .top : .center)
  }

  /// Volume, brightness, drive and network flashes: a strip beside (or under) the camera that grows
  /// into a card on hover. The strip is click-through; the card takes clicks for its action.
  private func hudContent(_ flash: IslandFlash, _ geometry: NotchGeometry) -> some View {
    let metrics = geometry.hudMetrics
    return HUDMorphView(flash: flash, metrics: metrics, expanded: geometry.hudHovered, below: geometry.hudBelowNotch)
      .compositingGroup()
      .offset(y: geometry.hudBelowNotch && !geometry.hudHovered ? metrics.closedHeight : 0)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  /// Idle notch: the chosen glances flank the camera housing.
  private func glanceWings(_ geometry: NotchGeometry) -> some View {
    HStack(spacing: 0) {
      if geometry.glanceLeft > 0 {
        IslandGlanceView(slot: .left, model: glances)
          .padding(.leading, NotchGeometry.compactPadding)
      }
      Spacer(minLength: 0)
      if geometry.glanceRight > 0 {
        IslandGlanceView(slot: .right, model: glances)
          .padding(.trailing, NotchGeometry.compactPadding)
      }
    }
    .frame(height: geometry.collapsedSize.height)
    .opacity(geometry.isFloating ? 0 : 1)
  }

  /// On the pill the glances ride in small capsules of their own on either side.
  @ViewBuilder
  private func pillGlances(_ geometry: NotchGeometry) -> some View {
    if geometry.isFloating, route == .idle {
      HStack(spacing: 0) {
        Color.clear.frame(width: 0).overlay(alignment: .trailing) {
          pillGlance(.left, height: geometry.collapsedSize.height).padding(.trailing, NotchGeometry.bubbleGap)
        }
        Color.clear.frame(width: geometry.collapsedSize.width)
        Color.clear.frame(width: 0).overlay(alignment: .leading) {
          pillGlance(.right, height: geometry.collapsedSize.height).padding(.leading, NotchGeometry.bubbleGap)
        }
      }
      .frame(height: geometry.collapsedSize.height)
    }
  }

  @ViewBuilder
  private func pillGlance(_ slot: GlanceSlot, height: CGFloat) -> some View {
    let shown = slot == .left ? glances.visible(for: slot).reversed() : glances.visible(for: slot)
    if !shown.isEmpty {
      HStack(spacing: 10) {
        ForEach(Array(shown), id: \.self) { glance in IslandGlanceContent(glance: glance, model: glances) }
      }
      .padding(.horizontal, 12).frame(height: height)
      .background(.black, in: Capsule())
      .transition(.opacity.combined(with: .scale(scale: 0.85)))
      .fixedSize()
    }
  }

  /// A live activity in the closed island. Notch: glyph centred in the left wing, value centred in
  /// the right, both clear of the housing. Pill: music, calls and recording keep their glyph at the
  /// leading end (and waveform at the trailing one); every other activity is one centred glyph + value group (see `CompactLayout`).
  private func activityRow(_ geometry: NotchGeometry) -> some View {
    HStack(spacing: 0) {
      if let activity = activities.primary, geometry.hasLiveActivity {
        if !geometry.isFloating {
          let wings = notchWings(geometry)
          CompactWingsRow(
            leftWing: wings.left, rightWing: wings.right, notchWidth: geometry.notchWidth, shoulder: geometry.closedShoulder
          ) {
            activityLeading(activity, geometry)
          } trailing: {
            compactTrailing(activity)
          }
        } else if NotchGeometry.pillSplitsEnds(activity) {
          HStack(spacing: 0) {
            activityLeading(activity, geometry)
            Spacer(minLength: CompactLayout.groupSpacing)
            compactTrailing(activity)
          }
          .padding(.horizontal, CompactLayout.pillLeading)
        } else {
          CompactGroupRow {
            activityLeading(activity, geometry)
          } trailing: {
            compactTrailing(activity)
          }
        }
      }
    }
    .frame(height: geometry.collapsedSize.height)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(activities.primary?.title ?? "Brim")
  }

  /// The two wings of the closed notch: uneven when the left one carries a track title.
  private func notchWings(_ geometry: NotchGeometry) -> (left: CGFloat, right: CGFloat) {
    let base = (geometry.collapsedSize.width - geometry.notchWidth) / 2
    let skew = (geometry.wingExtras.left - geometry.wingExtras.right) / 2
    return (max(0, base + skew), max(0, base - skew))
  }

  @ViewBuilder
  private func activityLeading(_ activity: IslandActivity, _ geometry: NotchGeometry) -> some View {
    HStack(spacing: 6) {
      activityGlyph(activity).frame(width: NotchGeometry.compactGlyph, height: NotchGeometry.compactGlyph)
      if activity == .music, compactTitle != nil, let track = nowPlaying.track {
        CompactTrackTitle(track: track, hasNotch: !geometry.isFloating, width: geometry.compactTitleWidth)
      }
      // A download's time left sits beside its arrow, left of the camera (the wing is sized for it).
      if activity == .download, !geometry.isFloating, let snapshot = extensions.downloads.active {
        DownloadCompactTimeLeft(snapshot: snapshot)
      }
    }
  }

  @ViewBuilder
  private func compactTrailing(_ activity: IslandActivity) -> some View {
    if CompactActivityHooks.drawsTrailing(activity) {
      CompactActivityHooks.trailing(activity, center: extensions)
    } else {
      defaultCompactTrailing(activity)
    }
  }

  @ViewBuilder
  private func defaultCompactTrailing(_ activity: IslandActivity) -> some View {
    switch activity {
    case .recording:
      EmptyView()
    case .timer:
      if let timer = timers.activeTimer {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          CompactTimerReadout(remaining: timer.remaining(at: context.date))
        }
      }
    case .call:
      Image(systemName: "waveform").font(.system(size: 14))
        .foregroundStyle(.green.opacity(0.85)).frame(width: 23)
    case .music:
      if let track = nowPlaying.track {
        AutomixWaveformSlot(track: track).frame(width: 23, height: 18)
      } else {
        PlaybackWaveform(isPlaying: false).frame(width: 23, height: 18)
      }
    case .agent where extensions.coding.session?.isLive() == true:
      if let session = extensions.coding.session {
        AgentStateIndicator(session: session, liveCount: extensions.coding.sessions.filter { $0.isLive() }.count)
      }
    case .system:
      if let flash = extensions.flashes.current {
        IslandFlashReadout(flash: flash, floating: presentation.geometry.isFloating)
          .transition(.blurReplace)
          .id(flash.id)
      }
    default:
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        Text(extensions.compactValue(activity)).font(CompactLayout.labelFont)
          .foregroundStyle(IslandInk.primary)
          .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).truncationMode(.tail)
          .frame(maxWidth: NotchGeometry.compactTrailingWidth(for: activity))
          .contentTransition(.numericText())
      }
    }
  }

  @ViewBuilder
  private func activityGlyph(_ activity: IslandActivity) -> some View {
    if CompactActivityHooks.drawsGlyph(activity) {
      CompactActivityHooks.glyph(activity, center: extensions)
    } else {
      defaultActivityGlyph(activity)
    }
  }

  @ViewBuilder
  private func defaultActivityGlyph(_ activity: IslandActivity) -> some View {
    switch activity {
    case .recording:
      RecordingStatusDot().matchedGeometryEffect(id: "recording-dot", in: activityNamespace)
    case .timer:
      if let timer = timers.activeTimer {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          TimerProgressGlyph(
            remaining: timer.remaining(at: context.date), duration: timer.duration,
            paused: timer.isPaused)
        }
      }
    case .call:
      CallCompactGlyph()
    case .music:
      CompactArtwork(image: nowPlaying.track?.artwork, size: 24)
        .modifier(ElasticStretch(stretch: presentation.trackStretch, reduceMotion: reduceMotion, reference: 30))
    case .browser:
      if let browser = extensions.browser.snapshot?.browser ?? extensions.browser.frontBrowser {
        BrowserIcon(browser: browser).frame(width: 18, height: 18)
      }
    case .agent where extensions.coding.session?.isLive() == true:
      AgentGlyph(tool: extensions.coding.session?.tool ?? .claude, size: 20)
        // A one-shot hop on state changes; a repeating animation re-rendered the notch every frame.
        .keyframeAnimator(initialValue: 0.0, trigger: extensions.coding.session?.state) { glyph, lift in
          glyph.offset(y: lift)
        } keyframes: { _ in
          SpringKeyframe(-3, duration: 0.18)
          SpringKeyframe(0, duration: 0.3)
        }
    case .recorder:
      Image(systemName: "waveform").font(.system(size: CompactLayout.glyphSize, weight: .semibold))
        .foregroundStyle(IslandTint.recording).symbolEffect(.variableColor.iterative, isActive: true)
    case .devices where extensions.batteries.announced != nil:
      Image(systemName: extensions.batteries.announced?.glyph ?? activity.symbol)
        .font(.system(size: CompactLayout.glyphSize, weight: .semibold)).foregroundStyle(.white)
        .contentTransition(.symbolEffect(.replace))
    case .system:
      if let flash = extensions.flashes.current {
        Image(systemName: flash.symbol).font(.system(size: CompactLayout.glyphSize, weight: .semibold))
          .foregroundStyle(flash.tint)
          .contentTransition(.symbolEffect(.replace))
          .symbolEffect(.bounce, value: flash.id)
      }
    default:
      Image(systemName: activity.symbol).font(.system(size: CompactLayout.glyphSize, weight: .semibold))
        .foregroundStyle(IslandTint.color(for: activity))
    }
  }

  /// One detached bubble: a black circle as tall as the island, `bubbleGap` off its `side`. A click
  /// opens that activity (on the closed island the controller's hit test does it).
  private func bubble(_ side: IslandBubbleSide, geometry: NotchGeometry) -> some View {
    let shown = route.isHUD || route == .notification ? nil : presentation.bubbles.activity(on: side)
    let size = geometry.secondarySize
    let travel = size.width + NotchGeometry.bubbleGap
    // No neck against the open card: its glass would show a black bar across it.
    let bridge = presentation.isExpanded ? nil : IslandBubbleBridge(
      restGap: NotchGeometry.bubbleGap, islandCap: geometry.isFloating ? size.height / 2 : 0)
    // Always mounted: a bubble arriving pinches off the island, one leaving (or swallowed by the
    // opening card) merges back under it, one changing hands does both, on the shell's open spring.
    return IslandBubbleSlot(activity: shown, side: side, travel: travel, bridge: bridge,
                     spring: reduceMotion ? nil : NotchMotion.Spring.open) { activity in
      Button {
        selectActivity(activity)
      } label: {
        minimalGlyph(activity, diameter: size.height)
          .frame(width: size.width, height: size.height)
          .background(.black, in: Circle())
          .overlay {
            // External displays draw the island with a hairline edge; the bubble matches it.
            if geometry.isSimulatedNotch { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75) }
          }
          .contentShape(Circle())
      }
      .buttonStyle(IslandPressStyle(pressedScale: 0.9))
      .accessibilityLabel("Show \(L10n.tr(activity.title))")
      .help(activity.title)
    }
    .frame(width: size.width, height: size.height)
    .offset(x: side == .trailing ? travel : -travel)
  }

  /// What a bubble shows: see `IslandBubbleContent`.
  private func minimalGlyph(_ activity: IslandActivity, diameter: CGFloat) -> some View {
    IslandBubbleContent(activity: activity, diameter: diameter, nowPlaying: nowPlaying, timers: timers,
                        extensions: extensions) {
      activityGlyph(activity)
    }
  }

}
