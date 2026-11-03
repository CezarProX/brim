import AppKit
import SwiftUI

struct LocalSendPeer: Identifiable, Equatable {
  let device: LocalSendDevice
  let host: String
  let seenAt: Date
  var id: String { device.fingerprint }
}

struct LocalSendTransfer: Identifiable, Equatable {
  enum Phase: Equatable { case waiting, sending, done, failed(String) }
  let id = UUID()
  let alias: String
  var phase: Phase = .waiting
  var progress: Double = 0
}

/// Finds nearby LocalSend devices, sends files to them, and (if turned on) receives files.
@MainActor
final class LocalSendModel: ObservableObject {
  static let shared = LocalSendModel()
  @Published private(set) var peers: [LocalSendPeer] = []
  @Published private(set) var transfers: [LocalSendTransfer] = []
  @Published private(set) var isRunning = false
  @Published private(set) var errorMessage: String?
  private var discovery: LocalSendDiscovery?
  private var server: LocalSendServer?
  private var identity: LocalSendDevice?
  private var session: LocalSendReceiveSession?
  private let settings: AppSettings
  private let ask: @MainActor (LocalSendDevice, [LocalSendFileMeta]) async -> Bool
  /// The start in progress; a second `start()` waits for it instead of starting another server.
  private var starting: Task<Void, Never>?
  /// Bumped by `stop()`, so a start or an alert that was in flight knows it is out of date.
  private var generation = 0
  private var isPrompting = false
  private var promptLimiter = LocalSendPromptLimiter()
  var clock: () -> Date = { .now }
  /// An accepted transfer with nothing uploading for this long is dropped (the sender left).
  static let sessionIdleLimit: TimeInterval = 120

  /// `confirm` replaces the Accept/Decline alert (tests).
  init(
    settings: AppSettings = .shared,
    confirm: (@MainActor (LocalSendDevice, [LocalSendFileMeta]) async -> Bool)? = nil
  ) {
    self.settings = settings
    self.ask = confirm ?? { await LocalSendModel.confirm(sender: $0, files: $1) }
  }

  var acceptsFiles: Bool { settings.localSendReceiveEnabled }

  /// Starts discovery and the receive server when LocalSend is enabled in settings.
  func start() async {
    guard settings.localSendEnabled, !isRunning else { return }
    if let starting { return await starting.value }
    let ticket = generation
    let task = Task { await launch(ticket) }
    starting = task
    await task.value
  }

  private func launch(_ ticket: Int) async {
    defer { if ticket == generation { starting = nil } }
    errorMessage = nil
    do {
      let material = try await LocalSendIdentity.load()
      guard isCurrent(ticket) else { return }
      let server = LocalSendServer(handlers: makeHandlers())
      let port = try await server.start(identity: material.identity)
      // Turned off (or restarted) while the certificate or the listener was getting ready.
      guard isCurrent(ticket) else { return server.stop() }
      self.server = server
      let device = Self.makeDevice(alias: settings.localSendAlias, fingerprint: material.fingerprint, port: Int(port))
      let discovery = LocalSendDiscovery(identity: device)
      try discovery.start { [weak self] peer, host in
        Task { @MainActor in self?.sawPeer(peer, host: host) }
      }
      self.identity = device
      self.discovery = discovery
      isRunning = true
      discovery.announce()
    } catch {
      guard isCurrent(ticket) else { return }
      errorMessage = error.localizedDescription
      stop()
    }
  }

  private func isCurrent(_ ticket: Int) -> Bool { ticket == generation && settings.localSendEnabled }

  /// "Receive files" was switched off: forget any accepted transfer so its tokens stop working.
  func stopReceiving() { session = nil }

  func stop() {
    generation += 1
    starting = nil
    discovery?.stop()
    server?.stop()
    discovery = nil
    server = nil
    identity = nil
    session = nil
    peers = []
    isRunning = false
  }

  /// Fills the model with fixed content for previews and render tests.
  func loadPreview(peers: [LocalSendPeer], transfers: [LocalSendTransfer], running: Bool = true) {
    self.peers = peers
    self.transfers = transfers
    isRunning = running
  }

  /// Re-announces so devices answer again; older entries that stay silent drop off.
  func refresh() {
    let cutoff = Date()
    discovery?.announce()
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(3))
      peers.removeAll { $0.seenAt < cutoff }
    }
  }

  nonisolated static func makeDevice(alias: String, fingerprint: String, port: Int) -> LocalSendDevice {
    LocalSendDevice(
      alias: alias, version: LocalSendProtocol.version, deviceModel: "Mac", deviceType: "desktop",
      fingerprint: fingerprint, port: port, protocol: "https", download: false, announce: nil)
  }

  private func sawPeer(_ device: LocalSendDevice, host: String) {
    let peer = LocalSendPeer(device: device, host: host, seenAt: .now)
    peers = (peers.filter { $0.id != peer.id } + [peer]).sorted { $0.device.alias.localizedCaseInsensitiveCompare($1.device.alias) == .orderedAscending }
  }

  // MARK: Sending

  func send(_ files: [URL], to peer: LocalSendPeer) {
    guard let identity else { return }
    let transfer = LocalSendTransfer(alias: peer.device.alias)
    transfers.append(transfer)
    let id = transfer.id
    let client = LocalSendClient(device: peer.device, host: peer.host, sender: identity)
    Task {
      do {
        // Stays "waiting" until the other side accepts and the first bytes go out.
        try await client.send(files: files) { [weak self] value in
          Task { @MainActor in
            self?.update(id) {
              if $0.phase == .waiting { $0.phase = .sending }
              if $0.phase == .sending { $0.progress = value }
            }
          }
        }
        update(id) { $0.phase = .done; $0.progress = 1 }
        IslandFlashCenter.shared.show(L10n.tr("Sent to %@", peer.device.alias), symbol: "paperplane.fill", tint: .green)
      } catch {
        update(id) { $0.phase = .failed(error.localizedDescription) }
      }
    }
  }

  func clearFinished() {
    transfers.removeAll {
      switch $0.phase {
      case .done, .failed: true
      case .waiting, .sending: false
      }
    }
  }

  private func update(_ id: UUID, _ change: (inout LocalSendTransfer) -> Void) {
    guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
    change(&transfers[index])
  }

  // MARK: Receiving

  private func makeHandlers() -> LocalSendServerHandlers {
    LocalSendServerHandlers(
      info: { [weak self] in await self?.identity ?? Self.makeDevice(alias: "Brim", fingerprint: "", port: 0) },
      peerSeen: { [weak self] device, host in await self?.sawPeer(device, host: host) },
      prepare: { [weak self] request, address in await self?.prepare(request, from: address) ?? .failure(.forbidden) },
      destination: { [weak self] session, file, token in await self?.destination(session, file, token) ?? .failure(.notFound) },
      fileFinished: { [weak self] session, file, ok in await self?.finished(session, file, ok) },
      cancel: { [weak self] id in await self?.cancelSession(id) },
      receiving: { [weak self] in await self?.acceptsFiles ?? false })
  }

  /// One sender at a time: while the alert is up or a transfer is accepted, others get 409. A
  /// declined (or unanswered) address gets 429 for a while instead of a new alert.
  func prepare(_ request: LocalSendPrepareRequest, from address: String) async -> Result<LocalSendPrepareResponse, LocalSendStatus> {
    guard settings.localSendReceiveEnabled else { return .failure(.forbidden) }
    if let current = session, current.isStale(now: clock(), limit: Self.sessionIdleLimit) { session = nil }
    guard session == nil, !isPrompting else { return .failure(.conflict) }
    guard promptLimiter.allows(address, now: clock()) else { return .failure(.tooMany) }
    guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
      return .failure(.forbidden)
    }
    let metas = Array(request.files.values)
    let ticket = generation
    isPrompting = true
    let accepted = await ask(request.info, metas)
    isPrompting = false
    guard ticket == generation, settings.localSendReceiveEnabled else { return .failure(.forbidden) }
    guard accepted, !Task.isCancelled else {
      // Hanging up is not a "no": a phone that cancelled and re-sends at once gets a new alert.
      if Task.isCancelled {
        promptLimiter.recordWithdrawal(address, now: clock())
      } else {
        promptLimiter.recordDecline(address, now: clock())
      }
      return .failure(.forbidden)
    }
    guard session == nil else { return .failure(.conflict) }
    let next = LocalSendReceiveSession(sender: request.info, files: metas, folder: folder, now: clock())
    session = next
    return .success(LocalSendPrepareResponse(sessionId: next.id, files: next.tokens))
  }

  private func destination(_ id: String, _ file: String, _ token: String) -> Result<(URL, Int64), LocalSendStatus> {
    guard let session else { return .failure(.forbidden) }
    switch session.destination(sessionId: id, fileId: file, token: token) {
    case .success(let url):
      self.session?.beginUpload(now: clock())
      return .success((url, session.size(of: file) ?? 0))
    case .failure(.wrongSession), .failure(.badToken): return .failure(.forbidden)
    case .failure(.unknownFile): return .failure(.notFound)
    case .failure(.alreadyReceived): return .failure(.conflict)
    case .failure(.tooLarge): return .failure(LocalSendStatus(code: 413))
    }
  }

  private func finished(_ id: String, _ file: String, _ ok: Bool) {
    guard session?.id == id else { return }
    session?.endUpload(now: clock())
    if ok { session?.markReceived(file) }
    guard let current = session, current.isComplete || !ok else { return }
    session = nil
    guard ok else { return }
    IslandFlashCenter.shared.show(
      current.receivedCount == 1 ? L10n.tr("Received 1 file") : L10n.tr("Received %lld files", current.receivedCount),
      symbol: "arrow.down.circle.fill", tint: .green, detail: L10n.tr("from %@ · Downloads", current.sender.alias))
  }

  private func cancelSession(_ id: String) { if session?.id == id { session = nil } }

  /// The alert declines by itself after this long, a little before a sender would give up.
  static let promptTimeout: TimeInterval = 110

  /// Asks before anything is written. Brim only accepts files when the user says yes here. The
  /// alert goes away when the sender hangs up, and as a decline when nobody answers in time.
  private static func confirm(sender: LocalSendDevice, files: [LocalSendFileMeta]) async -> Bool {
    let total = files.reduce(Int64(0)) { $0 + $1.size }
    let alert = NSAlert()
    alert.messageText = files.count == 1
      ? L10n.tr("%@ wants to send 1 file", sender.alias) : L10n.tr("%@ wants to send %lld files", sender.alias, files.count)
    let names = files.prefix(4).map { LocalSendCodec.safeFileName($0.fileName) }.joined(separator: "\n")
    alert.informativeText = "\(names)\(files.count > 4 ? "\n…" : "")\n\n" + L10n.tr("%@ · saved to Downloads", ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
    alert.addButton(withTitle: L10n.tr("Accept"))
    alert.addButton(withTitle: L10n.tr("Decline"))
    let dismiss = { @Sendable in
      DispatchQueue.main.async { if NSApp.modalWindow === alert.window { NSApp.abortModal() } }
    }
    return await withTaskCancellationHandler {
      runPrompt(alert, dismiss: dismiss)
    } onCancel: {
      dismiss()
    }
  }

  private static func runPrompt(_ alert: NSAlert, dismiss: @escaping @Sendable () -> Void) -> Bool {
    guard !Task.isCancelled else { return false }
    let timer = Timer(timeInterval: promptTimeout, repeats: false) { _ in dismiss() }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertFirstButtonReturn
  }
}
