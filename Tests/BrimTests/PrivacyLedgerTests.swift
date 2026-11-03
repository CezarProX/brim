import Foundation
import Testing

@testable import Brim

struct PrivacyLedgerTests {
  private let zoom = PrivacyClient(device: .microphone, bundleID: "us.zoom.xos", name: "zoom.us")
  private let slack = PrivacyClient(device: .microphone, bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  /// The bare sensors are words of the UI and follow its language; app names stay as the app has them.
  @Test func sensorNamesAreTranslatedAndAppNamesAreNot() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let ro = try #require(Bundle(path: root.appendingPathComponent("Resources/ro.lproj").path))
    L10n.$bundle.withValue(ro) {
      #expect(PrivacyClient.camera.displayName == "Cameră")
      #expect(PrivacyClient.microphone.displayName == "Microfon")
      #expect(PrivacyClient(device: .camera, bundleID: "com.apple.FaceTime", name: "Camera").displayName == "Camera")
      #expect(zoom.displayName == "zoom.us")
    }
  }

  @Test func opensAndClosesSessionsAsAppsStartAndStop() {
    var ledger = PrivacyLedger()
    let started = ledger.update(.microphone, clients: [zoom], now: t0)
    #expect(!started)
    #expect(ledger.live.map(\.client) == [zoom])
    let ended = ledger.update(.microphone, clients: [], now: t0 + 120)
    #expect(ended, "Ending a session asks for a save")
    #expect(ledger.live.isEmpty)
    #expect(ledger.sessions == [PrivacySession(zoom, start: t0, end: t0 + 120)])
  }

  @Test func aShortGapContinuesTheSameSession() {
    var ledger = PrivacyLedger()
    ledger.update(.microphone, clients: [zoom], now: t0)
    ledger.update(.microphone, clients: [], now: t0 + 60)
    ledger.update(.microphone, clients: [zoom], now: t0 + 63)
    #expect(ledger.sessions.count == 1)
    #expect(ledger.live.first?.start == t0)
    ledger.update(.microphone, clients: [], now: t0 + 100)
    ledger.update(.microphone, clients: [zoom], now: t0 + 200)
    #expect(ledger.sessions.count == 2, "A real pause starts a new session")
  }

  @Test func microphoneAndCameraAreTrackedSeparately() {
    var ledger = PrivacyLedger()
    ledger.update(.microphone, clients: [zoom], now: t0)
    ledger.update(.camera, clients: [.camera], now: t0 + 5)
    ledger.update(.camera, clients: [], now: t0 + 65)
    #expect(ledger.live.map(\.client) == [zoom], "Turning the camera off leaves the microphone running")
    #expect(ledger.sessions.first { $0.device == .camera }?.bundleID == nil, "The camera is never attributed")
  }

  @Test func usageTotalsTodayPerAppMostRecentFirst() {
    var ledger = PrivacyLedger()
    ledger.update(.microphone, clients: [slack], now: t0)
    ledger.update(.microphone, clients: [], now: t0 + 180)
    ledger.update(.microphone, clients: [zoom], now: t0 + 600)
    ledger.update(.microphone, clients: [], now: t0 + 641)
    ledger.update(.microphone, clients: [slack], now: t0 + 1_000)
    let usage = ledger.usage(now: t0 + 1_030)
    #expect(usage.map(\.client) == [slack, zoom])
    #expect(usage[0].seconds == 210)
    #expect(usage[0].isLive)
    #expect(usage[1].seconds == 41)
    #expect(ledger.earlier(now: t0 + 1_030).map(\.client) == [zoom], "Earlier today leaves out what is live")
  }

  @Test func midnightClearsYesterdayAndCountsALiveSessionFromMidnight() {
    let midnight = t0 + 3_600
    var ledger = PrivacyLedger(sessions: [
      PrivacySession(slack, start: t0, end: t0 + 60),
      PrivacySession(zoom, start: t0 + 1_800),
    ])
    ledger.keepOnly(since: midnight)
    #expect(ledger.sessions == [PrivacySession(zoom, start: midnight)])
    #expect(ledger.usage(now: midnight + 90).first?.seconds == 90)
  }

  @Test func storesOnlyTheAppTheSensorAndTheTimes() throws {
    let data = try JSONEncoder().encode(PrivacySession(zoom, start: t0, end: t0 + 1))
    let keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
    #expect(Set(keys) == ["device", "bundleID", "name", "start", "end"])
  }

  @Test func theLedgerStaysSmall() {
    var ledger = PrivacyLedger()
    for step in 0..<(PrivacyLedger.limit + 40) {
      let now = t0 + Double(step) * 20
      ledger.update(.microphone, clients: [zoom], now: now)
      ledger.update(.microphone, clients: [], now: now + 10)
    }
    #expect(ledger.sessions.count <= PrivacyLedger.limit)
  }

  // MARK: Attribution

  private func process(_ bundleID: String, input: Bool = true, pid: Int32 = 1) -> AudioProcessInfo {
    AudioProcessInfo(objectID: UInt32(pid), pid: pid, bundleID: bundleID, isRunningOutput: false, isRunningInput: input)
  }

  private let apps = [
    "com.google.Chrome": "Google Chrome", "com.hnc.Discord": "Discord", "com.apple.FaceTime": "FaceTime",
    "io.github.cezarprox.brim": "Brim", "com.apple.controlcenter": "Control Center",
  ]

  private func resolve(_ bundleID: String) -> (bundleID: String, name: String)? {
    apps.first { $0.key.lowercased() == bundleID.lowercased() }.map { ($0.key, $0.value) }
  }

  @Test func helpersFoldIntoTheAppAndOnlyInputCounts() {
    let clients = MicrophoneAttribution.clients(
      from: [process("com.google.Chrome.helper.Renderer"), process("com.hnc.Discord", input: false)],
      own: "io.github.cezarprox.brim", app: resolve)
    #expect(clients == [PrivacyClient(device: .microphone, bundleID: "com.google.Chrome", name: "Google Chrome")])
  }

  @Test func daemonsBrimAndControlCenterAreNeverNamed() {
    let clients = MicrophoneAttribution.clients(
      from: [process("com.apple.CoreSpeech"), process("io.github.cezarprox.brim"), process("com.apple.controlcenter")],
      own: "io.github.cezarprox.brim", app: resolve)
    #expect(clients.isEmpty)
  }

  @Test func faceTimeCallsRecordThroughTheirDaemon() {
    let clients = MicrophoneAttribution.clients(from: [process("com.apple.avconferenced")], own: nil, app: resolve)
    #expect(clients.map(\.name) == ["FaceTime"])
  }
}
