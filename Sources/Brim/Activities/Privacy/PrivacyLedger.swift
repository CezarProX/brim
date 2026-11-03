import Foundation

/// The sensor a privacy session is about.
enum PrivacyDevice: String, Codable, Sendable {
  case microphone, camera
}

/// Who is using a sensor. The camera has no public per-app signal, so its client has no app.
struct PrivacyClient: Hashable, Sendable {
  let device: PrivacyDevice
  let bundleID: String?
  let name: String

  /// The camera as macOS reports it: in use, by an app it does not name.
  static let camera = PrivacyClient(device: .camera, bundleID: nil, name: "Camera")
  /// The microphone in use by nothing Brim can name (a system service).
  static let microphone = PrivacyClient(device: .microphone, bundleID: nil, name: "Microphone")

  /// What the UI shows: an app keeps its own name; a bare sensor ("Camera", "Microphone") is a UI word,
  /// stored in English and translated here.
  var displayName: String { bundleID == nil ? L10n.tr(name) : name }
}

/// One stretch of use. These fields are everything the ledger ever stores: no audio, no images,
/// no window titles.
struct PrivacySession: Codable, Equatable, Sendable {
  let device: PrivacyDevice
  let bundleID: String?
  let name: String
  var start: Date
  /// nil while the app is still using the sensor.
  var end: Date?

  init(_ client: PrivacyClient, start: Date, end: Date? = nil) {
    device = client.device
    bundleID = client.bundleID
    name = client.name
    self.start = start
    self.end = end
  }

  var client: PrivacyClient { PrivacyClient(device: device, bundleID: bundleID, name: name) }
  var isLive: Bool { end == nil }

  func duration(now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }
}

/// Today's total for one app on one sensor, for the "Earlier today" list.
struct PrivacyUsage: Identifiable, Equatable, Sendable {
  let client: PrivacyClient
  let seconds: TimeInterval
  let lastUsed: Date
  let isLive: Bool

  var id: String { "\(client.device.rawValue):\(client.bundleID ?? client.name)" }
}

/// Today's camera and microphone use: pure, so opening, merging, totals and the midnight reset can be tested.
struct PrivacyLedger: Equatable, Sendable {
  private(set) var sessions: [PrivacySession] = []
  /// An app that stops and starts again within this gap (a mute toggle, a new recording) continues
  /// its session instead of starting a new row.
  static let mergeGap: TimeInterval = 5
  /// Bounds the file: oldest finished sessions go first.
  static let limit = 300

  init(sessions: [PrivacySession] = []) { self.sessions = sessions }

  var live: [PrivacySession] { sessions.filter(\.isLive) }

  /// Makes `device`'s live sessions match `clients`: ends the ones that stopped, starts (or resumes,
  /// after a short gap) the ones that began. Returns true when a session ended, which is when it is saved.
  @discardableResult
  mutating func update(_ device: PrivacyDevice, clients: Set<PrivacyClient>, now: Date) -> Bool {
    var ended = false
    for index in sessions.indices where sessions[index].device == device && sessions[index].isLive {
      if !clients.contains(sessions[index].client) {
        sessions[index].end = max(now, sessions[index].start)
        ended = true
      }
    }
    let running = Set(live.map(\.client))
    for client in clients.sorted(by: { $0.name < $1.name }) where client.device == device && !running.contains(client) {
      if let index = sessions.lastIndex(where: { $0.client == client }), let end = sessions[index].end,
        now.timeIntervalSince(end) <= Self.mergeGap
      {
        sessions[index].end = nil
      } else {
        sessions.append(PrivacySession(client, start: now))
      }
    }
    trim()
    return ended
  }

  /// Ends every live session (Brim quitting).
  mutating func endAll(now: Date) {
    for index in sessions.indices where sessions[index].isLive { sessions[index].end = max(now, sessions[index].start) }
  }

  /// The midnight reset: drops what ended before `dayStart` and starts a session still running at
  /// midnight from midnight, so "today" only ever counts today.
  mutating func keepOnly(since dayStart: Date) {
    sessions = sessions.compactMap { session in
      if let end = session.end, end < dayStart { return nil }
      var kept = session
      kept.start = max(kept.start, dayStart)
      return kept
    }
  }

  /// Totals per app and sensor, most recently used first.
  func usage(now: Date) -> [PrivacyUsage] {
    var order: [PrivacyClient] = []
    var seconds: [PrivacyClient: TimeInterval] = [:]
    var last: [PrivacyClient: Date] = [:]
    var live: Set<PrivacyClient> = []
    for session in sessions {
      let client = session.client
      if seconds[client] == nil { order.append(client) }
      seconds[client, default: 0] += session.duration(now: now)
      last[client] = max(last[client] ?? .distantPast, session.end ?? now)
      if session.isLive { live.insert(client) }
    }
    return order.map {
      PrivacyUsage(client: $0, seconds: seconds[$0] ?? 0, lastUsed: last[$0] ?? now, isLive: live.contains($0))
    }
    .sorted { $0.lastUsed > $1.lastUsed }
  }

  /// Apps that used a sensor earlier today and are not using it now.
  func earlier(now: Date) -> [PrivacyUsage] { usage(now: now).filter { !$0.isLive } }

  private mutating func trim() {
    guard sessions.count > Self.limit else { return }
    var excess = sessions.count - Self.limit
    sessions.removeAll { session in
      guard excess > 0, !session.isLive else { return false }
      excess -= 1
      return true
    }
  }
}

/// Which apps are recording from the microphone, from Core Audio's per-process objects (macOS 14+).
enum MicrophoneAttribution {
  /// System helpers that hold input without being something the user opened.
  static let ignored: Set<String> = ["com.apple.controlcenter"]
  /// Daemons that record on behalf of an app the user knows.
  static let onBehalfOf = ["com.apple.avconferenced": "com.apple.FaceTime"]

  /// - Parameters:
  ///   - own: Brim's bundle id. Its own audio taps read as "input" and must not count.
  ///   - app: resolves a folded bundle id to a running app the user would recognise (regular or
  ///     menu-bar app). Daemons such as Siri's always-listening CoreSpeech resolve to nil and are dropped.
  static func clients(
    from processes: [AudioProcessInfo], own: String?, app: (String) -> (bundleID: String, name: String)?
  ) -> Set<PrivacyClient> {
    var result: Set<PrivacyClient> = []
    for process in processes where process.isRunningInput && !process.bundleID.isEmpty {
      let folded = onBehalfOf[process.bundleID] ?? AudioProcessGrouping.appBundleID(for: process.bundleID)
      guard let resolved = app(folded) else { continue }
      let lower = resolved.bundleID.lowercased()
      guard lower != own?.lowercased(), !ignored.contains(lower) else { continue }
      result.insert(PrivacyClient(device: .microphone, bundleID: resolved.bundleID, name: resolved.name))
    }
    return result
  }
}
