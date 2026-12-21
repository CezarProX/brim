import SwiftUI

/// The open island's pages (Home, Clipboard, Tray, Music, Widgets, Messages): which one shows, how big it is, and its content.
extension NotchShelfView {
  var page: IslandPage { presentation.navigation.page }
  var openedWidget: IslandWidgetTile? { presentation.navigation.openedWidget }

  /// Home is the widget shelf (its Media widget is the small player); a live activity's card
  /// takes its place while one leads or was picked. The full player lives on the Music page.
  var isShelfHome: Bool {
    guard page == .home, presentation.selectedActivity == nil || presentation.selectedActivity == .music
        || presentation.selectedActivity?.isPassiveStatus == true
    else { return false }
    return Self.showsShelf(homeTapped: presentation.homeTapped, editing: homeWidgets.isEditing, primary: selectedActivity)
  }

  /// What the open island shows, as one identity for the morph handoff: the page, and on Home which
  /// card `homePage` draws. Only a change of what is drawn swaps the content, so an activity starting
  /// or ending never remounts Clipboard, Tray or the terminal under the user.
  var morphContentKey: MorphContentKey {
    if page == .widgets { return MorphContentKey(page: page, activity: nil, widget: openedWidget) }
    guard page == .home, !isShelfHome else { return MorphContentKey(page: page, activity: nil) }
    let card = MorphContentKey.homeCard(selectedActivity, timerRunning: timers.activeTimer != nil)
    return MorphContentKey(page: .home, activity: card)
  }

  /// - Returns: true for the widget shelf, false for the leading activity's card.
  nonisolated static func showsShelf(homeTapped: Bool, editing: Bool, primary: IslandActivity?) -> Bool {
    editing || homeTapped || primary == nil || primary == .music || primary?.isPassiveStatus == true
  }

  /// The Music page: the full player, or the idle "Not playing" card when no track is known.
  var isMusicHome: Bool { page == .music }

  var isStatusHome: Bool {
    page == .home && !isShelfHome && (selectedActivity == .recording || selectedActivity == .timer)
  }

  /// Clearance above the player card: under the camera on a notched Mac, a small margin on the pill.
  var musicTopInset: CGFloat {
    presentation.geometry.isFloating ? 20 : max(45, presentation.geometry.notchHeight + 13)
  }

  /// The Home player card's size, Playing Next column included when the source has a queue.
  var musicCardSize: CGSize {
    let side = MusicPlayerCard.showsSidePanel(
      queueOpen: musicQueueOpen, queueAvailable: QueueCapability.supportsQueue(nowPlaying.track?.snapshot.source),
      lyricsOpen: musicLyricsOpen, outputsOpen: presentation.isPresentingAudioOutputs)
    return MusicPlayerCard.preferredSize(showsQueue: side, topInset: musicTopInset)
  }

  var isDropMode: Bool {
    presentation.isShowingDropTargets || !presentation.convertURLs.isEmpty || !presentation.localSendURLs.isEmpty
  }

  var preferredWidth: CGFloat? {
    if !presentation.convertURLs.isEmpty { return TransformPanelView.preferredWidth }
    if !presentation.localSendURLs.isEmpty { return IslandPageLayout.widgetsWidth }
    if presentation.isShowingDropTargets { return 420 }
    if isMusicHome { return musicCardSize.width + 2 * shoulderInset }
    switch page {
    case .music: return musicCardSize.width + 2 * shoulderInset
    case .tray, .messages: return IslandPageLayout.trayWidth
    case .clipboard, .widgets: return IslandPageLayout.widgetsWidth
    // Exact: the widget grid, its side padding (and edit margins), and the shape's shoulders. It stays
    // under NotchGeometry's 740 pt cap at every layout (HomeWidgetGridTests), so no card is ever cut.
    case .home: return isShelfHome ? homeWidgets.shelfWidth + 2 * shoulderInset : nil
    }
  }

  /// Width the open shape's shoulders take on each side; the floating pill has none.
  var shoulderInset: CGFloat {
    presentation.geometry.isFloating ? 0 : IslandPageLayout.openShoulder
  }

  var utilityContentHeight: CGFloat? {
    if !presentation.convertURLs.isEmpty { return transformPanelHeight ?? TransformPanelView.preferredHeight }
    if !presentation.localSendURLs.isEmpty { return 236 }
    if presentation.isShowingDropTargets { return 112 }
    if isMusicHome {
      return max(0, musicCardSize.height - max(presentation.geometry.notchHeight, 12))
    }
    switch page {
    case .music: return max(0, musicCardSize.height - max(presentation.geometry.notchHeight, 12))
    case .tray: return IslandPageLayout.trayHeight(count: tray.items.count)
    case .clipboard: return IslandPageLayout.clipboardHeight
    case .messages: return notifications.inboxPageHeight
    case .widgets:
      if openedWidget == .agents {
        // IslandOpenedWidget's chrome: 8 top, 34 back row with subtitle, 8 gap, 20 bottom.
        return AgentsHubHeightKey.pageHeight(content: agentsHubHeight, chrome: 70, cap: IslandWidgetTile.agents.openHeight)
      }
      return openedWidget?.openHeight ?? IslandPageLayout.widgetsHeight(tiles: IslandWidgetTile.allCases.count)
    case .home:
      if isShelfHome {
        return homeWidgets.shelfHeight
      }
      if isStatusHome { return nil }
      if selectedActivity == .agent {
        // contentInsets for an activity page: 10 under the band (18 when floating), 22 at the bottom.
        return AgentsHubHeightKey.pageHeight(content: agentsHubHeight, chrome: 36, cap: 250)
      }
      if selectedActivity == .privacy {
        // Fitted to its rows, so a single "in use" line never sits in an empty black page.
        let insets = contentInsets(presentation.geometry)
        let band = max(presentation.geometry.notchHeight, 12)
        return PrivacyActivityCard.contentHeight(ledger: extensions.privacyLedger, signals: extensions.signals)
          + insets.top + insets.bottom - band
      }
      return selectedActivity == .call ? 232 : 250
    }
  }

  /// Insets around the page content inside the shell.
  func contentInsets(_ geometry: NotchGeometry) -> EdgeInsets {
    let band = geometry.isFloating ? 0 : max(geometry.notchHeight, 12)
    if isNotificationOpen {
      return EdgeInsets(top: geometry.isFloating ? 6 : max(geometry.notchHeight, 12), leading: 0, bottom: 0, trailing: 0)
    }
    if !presentation.localSendURLs.isEmpty {
      return EdgeInsets(top: geometry.isFloating ? 16 : band + 8, leading: 22, bottom: 16, trailing: 22)
    }
    if !presentation.convertURLs.isEmpty {
      // The Transform header sits beside the camera, in the notch band.
      return EdgeInsets(top: geometry.isFloating ? 16 : 8, leading: 22, bottom: 18, trailing: 22)
    }
    if isMusicHome { return EdgeInsets(top: 0, leading: shoulderInset, bottom: 0, trailing: shoulderInset) }
    if !isDropMode && (page == .tray || (page == .widgets && openedWidget == nil)) {
      return EdgeInsets(top: geometry.isFloating ? 4 : band, leading: 0, bottom: 0, trailing: 0)
    }
    if page == .widgets || page == .clipboard || page == .messages {
      return EdgeInsets(top: geometry.isFloating ? 10 : band, leading: 0, bottom: 0, trailing: 0)
    }
    let side = isShelfHome ? HomeWidgetStore.horizontalPadding / 2 + shoulderInset : 28
    return EdgeInsets(top: geometry.isFloating ? 18 : band + 10, leading: side, bottom: 22, trailing: side)
  }

  /// The pages the stage builds ahead of time once the island has opened, in their default view
  /// (Home's shelf, the Widgets grid), each at the layout it has when shown that way.
  var warmPages: [(slot: IslandSlot, layout: IslandSlotLayout, still: Bool)] {
    var pages: [IslandPage] = [.clipboard, .widgets, .home, .music]
    if tray.items.count > 0 { pages.insert(.tray, at: 2) }
    return pages.map {
      (.page(MorphContentKey(page: $0, activity: nil)), warmLayout(for: $0), Self.stillPages.contains($0))
    }
  }

  /// Pages with nothing moving while hidden: they stay built when the island is closed. Home and
  /// Music carry a scrolling title, a waveform and a progress bar, and the Widgets grid its live
  /// tiles, which kept running hidden (measured at rest: all pages 55% of a core, these two ~5%).
  static let stillPages: Set<IslandPage> = [.clipboard, .tray]

  /// A page's layout in its default view, outside any drop or card mode: what `preferredWidth`,
  /// `utilityContentHeight` and `contentInsets` give while it is the page showing that way.
  func warmLayout(for page: IslandPage) -> IslandSlotLayout {
    var geometry = presentation.geometry
    geometry.compactMusicLayout = false
    geometry.compactStatusLayout = false
    geometry.notificationBodyHeight = nil
    let band = max(geometry.notchHeight, 12)
    let top = geometry.isFloating ? 0 : band
    let insets: EdgeInsets
    switch page {
    case .music:
      geometry.preferredWidth = musicCardSize.width + 2 * shoulderInset
      geometry.utilityContentHeight = max(0, musicCardSize.height - band)
      insets = EdgeInsets(top: 0, leading: shoulderInset, bottom: 0, trailing: shoulderInset)
    case .tray:
      geometry.preferredWidth = IslandPageLayout.trayWidth
      geometry.utilityContentHeight = IslandPageLayout.trayHeight(count: tray.items.count)
      insets = EdgeInsets(top: geometry.isFloating ? 4 : top, leading: 0, bottom: 0, trailing: 0)
    case .messages:
      geometry.preferredWidth = IslandPageLayout.trayWidth
      geometry.utilityContentHeight = notifications.inboxPageHeight
      insets = EdgeInsets(top: geometry.isFloating ? 10 : top, leading: 0, bottom: 0, trailing: 0)
    case .clipboard:
      geometry.preferredWidth = IslandPageLayout.widgetsWidth
      geometry.utilityContentHeight = IslandPageLayout.clipboardHeight
      insets = EdgeInsets(top: geometry.isFloating ? 10 : top, leading: 0, bottom: 0, trailing: 0)
    case .widgets:
      geometry.preferredWidth = IslandPageLayout.widgetsWidth
      geometry.utilityContentHeight = IslandPageLayout.widgetsHeight(tiles: IslandWidgetTile.allCases.count)
      insets = EdgeInsets(top: geometry.isFloating ? 4 : top, leading: 0, bottom: 0, trailing: 0)
    case .home:
      geometry.preferredWidth = homeWidgets.shelfWidth + 2 * shoulderInset
      geometry.utilityContentHeight = homeWidgets.shelfHeight
      let side = HomeWidgetStore.horizontalPadding / 2 + shoulderInset
      insets = EdgeInsets(top: geometry.isFloating ? 18 : band + 10, leading: side, bottom: 22, trailing: side)
    }
    return IslandSlotLayout(natural: geometry.naturalExpandedSize, scale: geometry.effectiveOpenScale,
                            size: geometry.expandedSize, insets: insets)
  }

  // MARK: Content

  /// What the open island shows now, as a stage slot: a card that takes it over, else the page.
  var currentOpenSlot: IslandSlot {
    if isNotificationOpen { return .card(.notification) }
    if !presentation.convertURLs.isEmpty { return .card(.convert) }
    if !presentation.localSendURLs.isEmpty { return .card(.localSend) }
    if presentation.isShowingDropTargets { return .card(.dropTargets) }
    return .page(morphContentKey)
  }

  /// A page drawn from its key alone, so the stage can show the page leaving and the page arriving
  /// at the same time. No transition, animation or delay of its own: the stage (`IslandStage`) fades,
  /// blurs and reveals it (IslandStageSourceTests holds this function to that).
  @ViewBuilder func pageContent(for key: MorphContentKey) -> some View {
    switch key.page {
    case .tray:
      FileTrayView(store: tray, selection: initialTraySelection)
    case .clipboard:
      ClipboardLibraryView(
        store: store, clipboard: clipboard, onConfirmationChange: { presentation.isPresentingLibraryConfirmation = $0 },
        onShare: { url in
          extensions.sharing.accept([url])
          openWidget(.share)
        })
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 20)
    case .widgets:
      IslandWidgetsPage(
        opened: key.widget, center: extensions, store: store, nowPlaying: nowPlaying, outputs: outputs,
        outputDrawer: $presentation.isPresentingAudioOutputs, weather: weather, open: openWidget,
        onClipboardConfirmation: { presentation.isPresentingLibraryConfirmation = $0 })
    case .music:
      musicPage
    case .home:
      homePage(card: key.activity)
    case .messages:
      NotificationInboxHost(model: notifications)
    }
  }

  /// Home with `card` (nil: the widget shelf), as `homePage` resolves it.
  @ViewBuilder func homePage(card: IslandActivity?) -> some View {
    switch card {
    case nil:
      shelf
    case .recording?:
      ScreenRecordingActivityView(model: recording, namespace: activityNamespace)
    case .timer?:
      if let timer = timers.activeTimer { NativeTimerActivityView(timer: timer, model: timers) } else { shelf }
    case .call?:
      CallActivityView(
        model: calls, embedded: true,
        onConfirmationChange: { presentation.isPresentingCallConfirmation = $0 })
    case let activity?:
      ScrollView {
        ExtendedActivityView(activity: activity, center: extensions)
          .frame(maxWidth: .infinity, alignment: .topLeading)
      }
      .scrollIndicators(.hidden)
    }
  }

  /// The idle card and the player share a footprint; they cross-fade as music starts or stops
  /// (a change inside the page, not a page change).
  var musicPage: some View {
    musicCard.animation(NotchMotion.layout(reduceMotion: reduceMotion), value: nowPlaying.track == nil)
  }

  @ViewBuilder private var musicCard: some View {
    if nowPlaying.track != nil {
      MusicPlayerCard(
        model: nowPlaying, queue: playingNext, outputs: outputs, topInset: musicTopInset, showsQueue: $musicQueueOpen,
        showsLyrics: $musicLyricsOpen,
        showsOutputs: $presentation.isPresentingAudioOutputs
      )
      .onReceive(NotificationCenter.default.publisher(for: DemoController.lyricsRequest)) { note in
        guard DemoController.isRequested, let on = note.object as? Bool else { return }
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) { musicLyricsOpen = on }
      }
      .transition(.opacity)
    } else {
      HomeIdlePlayerCard(model: nowPlaying)
        .padding(EdgeInsets(top: musicTopInset, leading: 20, bottom: 20, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
    }
  }

  private var shelf: some View {
    IslandWidgetShelf(
      layout: homeWidgets, center: extensions, store: store, nowPlaying: nowPlaying,
      openTool: openTool, showShelf: { openWidget(.clipboard) })
  }

  // MARK: Navigation

  func setPage(_ destination: IslandPage) {
    guard destination != page || presentation.selectedActivity != nil || destination == .home || openedWidget != nil
    else { return }
    withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
      presentation.navigate(to: .showing(destination))
      presentation.refreshBubbles()
    }
  }

  /// Opens a widget on the Widgets page (nil goes back to the grid).
  func openWidget(_ widget: IslandWidgetTile?) {
    withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
      presentation.navigate(to: .opening(widget))
    }
  }

  /// The tabs the capsule shows and the swipe walks.
  var visiblePages: [IslandPage] {
    IslandPageOrder.visible(trayCount: tray.items.count, current: page, messageCount: notifications.inbox.conversations.count)
  }

  /// Two-finger swipe: move to the neighbouring page (Home, Clipboard, Tray, Widgets).
  func stepPage(_ delta: Int) {
    if let next = IslandPageOrder.page(from: page, delta: delta, in: visiblePages) { setPage(next) }
  }

  func openTool(_ activity: IslandActivity?) {
    openWidget(activity.flatMap(IslandWidgetTile.init(activity:)))
  }

  func selectActivity(_ activity: IslandActivity) {
    // The song opens the Music page; every other activity shows its card on Home.
    guard activity != .music else { setPage(.music); return }
    withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) {
      presentation.navigate(to: .showing(.home))
      presentation.homeTapped = false
      presentation.selectedActivity = activity
      presentation.refreshBubbles()
    }
  }
}
