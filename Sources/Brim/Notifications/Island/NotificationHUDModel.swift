// NotificationHUDModel.swift
// Brim
//
// Owns the notification card shown in the island: capture sources, filtering, de-duplication,
// the queue and the auto-dismiss timer. The shell observes `current` and `overflow`.

import AppKit
import Combine

@MainActor
final class NotificationHUDModel: ObservableObject {
  /// The app's model: the only one that reads Messages' database for pictures.
  static let shared: NotificationHUDModel = {
    let model = NotificationHUDModel()
    model.attachmentLookup = { MessagesAttachmentLookup.find(for: $0) }
    model.databaseAccess = { MessagesDatabaseAccess.probe() }
    return model
  }()

  @Published private(set) var queue = NotificationQueue()
  @Published private(set) var needsAccessibility = false
  /// Recent chats for the Messages page; survives the card's dismissal, not a relaunch.
  @Published private(set) var inbox = NotificationInbox()
  /// The Messages page row whose reply bar is open.
  @Published private(set) var openConversation: InboxConversation.ID?
  /// Drafts, sending and the inline link panel for the card's reply bar.
  let replies: ReplyCoordinator
  /// What a card shows once a reply went out: "You: …", or the voice message's player row.
  @Published private(set) var sent: [UUID: SentReply] = [:]
  /// Pictures found for Messages cards. Needs Full Disk Access, which Brim never asks for here:
  /// without it this stays empty and the card shows the locked "Photo" row instead.
  @Published private(set) var attachments: [UUID: URL] = [:]
  /// Cards that look like a picture but cannot be read for lack of Full Disk Access.
  @Published private(set) var lockedPhotos: Set<UUID> = []
  /// The card whose picture is open under it.
  @Published private(set) var photoOpen: UUID?
  /// The card's voice message recorder and the player for sent ones.
  let voice: VoiceNoteRecorder
  let player = VoiceNotePlayer()
  /// Finds a card's picture; runs off the main thread. Off for every model but `shared`, so tests,
  /// the tour and previews never open the user's Messages database.
  var attachmentLookup: @Sendable (NotificationContent) -> URL? = { _ in nil }
  /// Whether Messages' database can be read, found without prompting. `.missing` (no lock, ever) for
  /// every model but `shared`, so tests never touch the real chat.db.
  var databaseAccess: @Sendable () -> MessagesDatabaseAccess = { .missing }
  /// Looks again a little later: the banner can arrive before Messages has saved the picture.
  static let attachmentRetries: [Double] = [0, 1.5, 4]

  typealias ReplyState = InlineReplyState
  var replyState: ReplyState { replies.state }

  var current: NotificationContent? { queue.current }
  var overflow: Int { queue.overflow }

  private var deduper = NotificationDeduper()
  private let observer = NotificationBannerObserver()
  private let usernoted = UsernotedReader()
  /// The usernoted database is copied and read here, never on the main thread. Only this queue touches `usernoted`.
  private let usernotedQueue = DispatchQueue(label: "Brim.Usernoted", qos: .utility)
  private var usernotedReading = false
  private var pollTimer: Timer?
  /// Polls for Accessibility while the feature is on but not yet trusted, so it starts the moment
  /// the user allows Brim in System Settings instead of after a relaunch.
  private var trustTimer: Timer?
  private let trust: TrustAccess
  private var dismissTask: Task<Void, Never>?
  private var paused = false
  private let settings: AppSettings
  private var replyWatch: AnyCancellable?
  private var heldByReply = false
  private var voiceWatch: AnyCancellable?
  private var activeWatch: AnyCancellable?
  /// Re-checks Full Disk Access every 2 s, only while the current card is locked.
  private var lockTimer: Timer?
  /// The file picker of the "+" button is open: the card must stay.
  private var pickingFile = false
  /// Replies on their way, by the notification they answer, so the thread shows them once sent.
  private var outgoing: [UUID: (conversation: InboxConversation.ID, reply: SentReply)] = [:]

  /// How the model checks and asks for Accessibility; injectable so tests never prompt.
  struct TrustAccess {
    var isTrusted: @MainActor () -> Bool = { NotificationBannerObserver.isTrusted }
    var request: @MainActor () -> Void = { NotificationBannerObserver.requestTrust() }
  }

  init(settings: AppSettings = .shared, replies: ReplyCoordinator? = nil, trust: TrustAccess = TrustAccess(),
       voice: VoiceNoteRecorder? = nil) {
    self.settings = settings
    self.trust = trust
    self.replies = replies ?? ReplyCoordinator()
    self.voice = voice ?? VoiceNoteRecorder()
    self.replies.onSent = { [weak self] id in self?.replySent(id) }
    replyWatch = self.replies.objectWillChange.sink { [weak self] _ in
      self?.objectWillChange.send()
      Task { @MainActor [weak self] in self?.syncReplyHold() }
    }
    // Full Disk Access granted while Brim ran unlocks the photo row without a restart.
    activeWatch = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in Task { @MainActor [weak self] in self?.refreshPhotoAccess() } }
    // Only the recorder's state matters here; its 20 Hz levels redraw the recorder bar alone.
    voiceWatch = self.voice.$state.removeDuplicates().dropFirst().sink { [weak self] _ in
      self?.objectWillChange.send()
      Task { @MainActor [weak self] in self?.syncReplyHold() }
    }
  }

  /// The island stays open (no hover collapse, no timeout) while this is true.
  var holdsIslandOpen: Bool { current != nil && holdsCard }

  /// Linking, sending, recording or picking a file holds the card.
  private var holdsCard: Bool { replies.holdsIslandOpen || voice.state.isActive || pickingFile }

  /// Height of the open card below the notch, for the island's geometry.
  var cardBodyHeight: CGFloat {
    guard let current else { return NotificationCardMetrics.plain }
    return NotificationCardMetrics.height(NotificationCardMetrics.Layout(
      replyBar: current.supportsReply, linking: replies.linkingItemID == current.id,
      attachmentChip: attachments[current.id] != nil, lockedPhoto: lockedPhotos.contains(current.id),
      photoOpen: photoOpen == current.id, sent: sent[current.id], replyCaption: showsReplyCaption))
  }

  /// The reply bar (or the recorder) has a line under it: a failure, a microphone note or "Connecting…".
  private var showsReplyCaption: Bool {
    if case .failed = voice.state { return true }
    switch replyState {
    case .failed, .connecting: return true
    default: return false
    }
  }

  // MARK: Lifecycle

  /// Call at launch and whenever a notification setting changes.
  func start() {
    stop()
    guard settings.notificationHUDEnabled else { return }
    WebMessengers.warmUp()
    observer.hidesBanner = settings.notificationHUDHideBanner
    observer.onContent = { [weak self] in self?.ingest($0) }
    needsAccessibility = !trust.isTrusted()
    if needsAccessibility {
      trust.request()
      trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.checkTrust() }
      }
    } else {
      observer.start()
    }
    if settings.notificationHUDUsernotedFallback, UsernotedReader.isReadable { startPolling() }
  }

  /// Starts reading banners once Accessibility has been granted.
  func checkTrust() {
    guard needsAccessibility, trust.isTrusted() else { return }
    needsAccessibility = false
    trustTimer?.invalidate()
    trustTimer = nil
    observer.start()
  }

  func stop() {
    observer.stop()
    trustTimer?.invalidate()
    trustTimer = nil
    pollTimer?.invalidate()
    pollTimer = nil
    dismissTask?.cancel()
    queue = queue.cleared()
    clearBannerExtras()
  }

  private func startPolling() {
    // A banner read through Accessibility can arrive again from the database a poll (2 s plus the copy) later.
    deduper = NotificationDeduper(window: 8)
    let reader = usernoted
    usernotedQueue.async { reader.resetHighWater() }  // nothing delivered while stopped is replayed
    pollUsernoted()  // the first read records the high-water mark
    pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.pollUsernoted() }
    }
  }

  private func pollUsernoted() {
    guard !usernotedReading else { return }
    usernotedReading = true
    let reader = usernoted
    usernotedQueue.async { [weak self] in
      let items = reader.newContent()
      Task { @MainActor in
        guard let self else { return }
        self.usernotedReading = false
        guard self.pollTimer != nil else { return }
        for var item in items {
          if let id = item.bundleID { item.appName = NotificationAppResolver.shared.displayName(forBundleID: id) }
          self.ingest(item)
        }
      }
    }
  }

  // MARK: Intake

  func ingest(_ content: NotificationContent, now: Date = Date()) {
    guard settings.notificationHUDEnabled, !content.isEmpty,
      NotificationFilter(denied: settings.notificationHUDDeniedApps, allowed: settings.notificationHUDAllowedApps)
        .permits(bundleID: content.bundleID, appName: content.appName),
      !(settings.notificationHUDHideWhileSharing && ScreenSharingProbe.isSharing),
      deduper.accept(content, now: now)
    else { return }
    var shown = content
    if !settings.notificationHUDShowBody { shown.body = "" }
    let before = queue
    queue = queue.merging(shown)
    inbox = inbox.recording(shown)
    if let open = openConversation, open == InboxConversation.key(for: shown) { markRead(open) }
    // A new message in the chat on screen updated the card in place: it reads as fresh again.
    let merged = before.current != nil && queue.current?.id == before.current?.id && queue.current != before.current
    let target = merged ? (queue.current ?? shown) : shown
    if merged {
      sent[target.id] = nil
      attachments[target.id] = nil
      lockedPhotos.remove(target.id)
      if photoOpen == target.id { photoOpen = nil }
      scheduleDismiss()
    }
    if before.current == nil { replies.resetState(); scheduleDismiss() }
    // The decision uses the original body: `shown.body` is blank when previews are off.
    if content.bundleID == NotificationApps.messages { refreshPhotoAccess() }
    lookUpAttachment(for: target, originalBody: content.body)
    syncLockTimer()
  }

  /// Messages card: look for its picture when the database can be read, or mark it locked when it
  /// looks like a picture but Full Disk Access is missing.
  private func lookUpAttachment(for item: NotificationContent, originalBody: String) {
    guard item.bundleID == NotificationApps.messages else { return }
    // Privacy choice: with message previews off the island never shows what a message says, so it must
    // not reveal that one is a picture either. No lookup and no lock.
    guard settings.notificationHUDShowBody else { return }
    switch databaseAccess() {
    case .readable: runAttachmentLookup(for: item)
    case .denied:
      if MessagesAttachmentHint.classify(originalBody) == .placeholder { lockedPhotos.insert(item.id) }
    case .missing: break
    }
  }

  /// Looks for the picture off the main thread, a few times while Messages saves it. A result for a
  /// message the card no longer shows is dropped.
  private func runAttachmentLookup(for item: NotificationContent) {
    let lookup = attachmentLookup
    Task { [weak self] in
      for delay in Self.attachmentRetries {
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        let found = await Task.detached(priority: .utility) { lookup(item) }.value
        guard let self, self.isShowing(item) else { return }
        if let found {
          self.attachments[item.id] = found
          return
        }
      }
    }
  }

  /// Full Disk Access may have been granted since the card was locked: when the database turns
  /// readable, every lock goes and the current card gets the normal lookup.
  func refreshPhotoAccess() {
    guard !lockedPhotos.isEmpty, databaseAccess() == .readable else { return }
    lockedPhotos = []
    syncLockTimer()
    if let current, current.bundleID == NotificationApps.messages { runAttachmentLookup(for: current) }
  }

  /// The 2 s re-check runs only while the current card is locked.
  private func syncLockTimer() {
    let locked = queue.current.map { lockedPhotos.contains($0.id) } ?? false
    if locked, lockTimer == nil {
      lockTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
        Task { @MainActor [weak self] in self?.refreshPhotoAccess() }
      }
    } else if !locked {
      lockTimer?.invalidate()
      lockTimer = nil
    }
  }

  func openFullDiskAccessSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
      NSWorkspace.shared.open(url)
    }
  }

  /// The card for `item` (this exact message) is on screen or waiting.
  private func isShowing(_ item: NotificationContent) -> Bool {
    if let current = queue.current, current.id == item.id { return current.date == item.date }
    return queue.pending.contains { $0.id == item.id }
  }

  // MARK: User actions

  func dismiss() {
    if let id = queue.current?.id {
      replies.cardClosed(id)
      sent[id] = nil
      attachments[id] = nil
      lockedPhotos.remove(id)
    }
    photoOpen = nil
    if voice.state.isActive { voice.cancel() }
    player.stop()
    queue = queue.dismissed()
    paused = false
    scheduleDismiss()
    syncLockTimer()
  }

  private func clearBannerExtras() {
    sent = [:]
    attachments = [:]
    lockedPhotos = []
    syncLockTimer()
    photoOpen = nil
    outgoing = [:]
    if voice.state.isActive { voice.cancel() }
    player.stop()
  }

  func open(_ item: NotificationContent) {
    if let id = item.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
    dismiss()
  }

  /// Hovering or typing in the card holds it open.
  func setPaused(_ value: Bool) {
    paused = value
    value ? dismissTask?.cancel() : scheduleDismiss()
  }

  func reply(_ text: String, to item: NotificationContent) {
    guard item.supportsReply else { return }
    outgoing[item.id] = (InboxConversation.key(for: item), .text(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    replies.send(text, to: item)
  }

  // MARK: Chat banner

  func togglePhoto(_ item: NotificationContent) {
    guard attachments[item.id] != nil else { return }
    photoOpen = photoOpen == item.id ? nil : item.id
  }

  /// The expand button: the picture in the default viewer (Preview).
  func openAttachment(_ item: NotificationContent) {
    guard let url = attachments[item.id] else { return }
    NSWorkspace.shared.open(url)
  }

  /// The voice message's send arrow (it stops a recording that is still running).
  func sendVoice(to item: NotificationContent) {
    guard item.replyChannel == .messages, let memo = voice.prepareToSend() else { return }
    outgoing[item.id] = (InboxConversation.key(for: item), .audio(memo))
    Task { [weak self] in
      guard let self else { return }
      let delivered = await self.replies.sendFile(memo.url, to: item)
      if !delivered { self.outgoing[item.id] = nil }
      self.voice.sendFinished(success: delivered)
    }
  }

  /// The "+" button: pick a file and send it to the chat through Messages.
  func attachFile(to item: NotificationContent) {
    guard item.replyChannel == .messages, !replies.state.isBusy, !pickingFile else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.prompt = L10n.tr("Send")
    pickingFile = true
    syncReplyHold()
    NSApp.activate(ignoringOtherApps: true)
    panel.begin { [weak self] response in
      let picked = response == .OK ? panel.url : nil
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.pickingFile = false
        self.syncReplyHold()
        guard let picked, self.queue.current?.id == item.id else { return }
        self.outgoing[item.id] = (InboxConversation.key(for: item), .file(name: picked.lastPathComponent))
        if await !self.replies.sendFile(picked, to: item) { self.outgoing[item.id] = nil }
      }
    }
  }

  func replyFieldFocused(_ item: NotificationContent) { replies.prepare(for: item) }

  // MARK: Messages page

  /// Replies to the conversation's newest message and marks it read.
  func reply(_ text: String, in conversation: InboxConversation) {
    reply(text, to: conversation.latest)
    markRead(conversation.id)
  }

  /// A row click opens its reply bar (closing any other) and marks it read; a second click closes it.
  func toggleConversation(_ conversation: InboxConversation) {
    openConversation = openConversation == conversation.id ? nil : conversation.id
    markRead(conversation.id)
  }

  func openApp(for conversation: InboxConversation) {
    if let id = conversation.latest.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
    markRead(conversation.id)
  }

  func markRead(_ id: InboxConversation.ID) { inbox = inbox.markingRead(id) }

  func removeConversation(_ id: InboxConversation.ID) {
    inbox = inbox.removing(id)
    if openConversation == id { openConversation = nil }
  }

  func clearInbox() {
    inbox = inbox.cleared()
    openConversation = nil
  }

  /// Height of the Messages page below the camera band, for the island's geometry.
  var inboxPageHeight: CGFloat {
    let open = inbox.conversations.first { $0.id == openConversation }
    return NotificationInboxLayout.height(
      count: inbox.conversations.count, threadOpen: open != nil,
      linking: open != nil && replies.linkingItemID == open?.latest.id)
  }

  private func replySent(_ id: UUID) {
    if let out = outgoing.removeValue(forKey: id) {
      inbox = inbox.recordingReply(out.reply.line, to: out.conversation)
      // The card now reads "You: …" (or shows the voice message) until it times out as usual.
      if queue.current?.id == id { sent[id] = out.reply }
    }
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(900))
      guard let self else { return }
      // The open thread stays, ready for the next reply.
      if self.openConversation != nil || self.queue.current?.id == id { self.replies.resetState() }
    }
  }

  /// Linking, sending, recording or picking a file holds the card: no auto-dismiss until it is done.
  private func syncReplyHold() {
    let hold = holdsCard
    guard hold != heldByReply else { return }
    heldByReply = hold
    hold ? dismissTask?.cancel() : scheduleDismiss()
  }

  // MARK: Auto-dismiss

  private func scheduleDismiss() {
    dismissTask?.cancel()
    guard queue.current != nil, !paused, !heldByReply else { return }
    let seconds = settings.notificationHUDDuration
    dismissTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      self?.dismiss()
    }
  }
}

/// Best-effort screen-sharing detection. macOS has no public "someone is sharing" API, so this
/// checks for mirrored displays and for the floating controls of common sharing apps.
enum ScreenSharingProbe {
  static var isSharing: Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 8)
    var count: UInt32 = 0
    if CGGetOnlineDisplayList(8, &ids, &count) == .success, ids.prefix(Int(count)).contains(where: { CGDisplayIsInMirrorSet($0) != 0 }) {
      return true
    }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { window in
      let name = (window[kCGWindowName as String] as? String)?.lowercased() ?? ""
      return name.contains("share toolbar") || name.contains("screen sharing") || name.contains("sharing indicator")
    }
  }
}

// MARK: Filmed demo

extension NotificationHUDModel {
  /// Shows `content` as if it had just arrived (`--demo` filming). It skips the app filters and the
  /// screen-sharing check, which the filming tool's screen recording would trip, and holds the card.
  func presentForDemo(_ content: NotificationContent) {
    let wasEmpty = queue.current == nil
    queue = queue.enqueued(content)
    inbox = inbox.recording(content)
    if wasEmpty { replies.resetState() }
    setPaused(true)
  }

  /// Swaps the Messages page's chats (the user's real ones while filming); returns what was there.
  func replaceInboxForDemo(with next: NotificationInbox) -> NotificationInbox {
    let previous = inbox
    inbox = next
    openConversation = nil
    return previous
  }
}
