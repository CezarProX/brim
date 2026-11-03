import Foundation
import Network
import Testing

@testable import Brim

struct LocalSendProtocolTests {
  private let device = LocalSendDevice(
    alias: "Nice Orange", version: "2.0", deviceModel: "Samsung", deviceType: "mobile",
    fingerprint: "abc123", port: 53317, protocol: "https", download: true, announce: true)

  @Test func announcementEncodesTheSpecFieldsAndRoundTrips() throws {
    let data = try #require(LocalSendCodec.announcement(for: device, announce: true))
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["alias"] as? String == "Nice Orange")
    #expect(object["version"] as? String == "2.0")
    #expect(object["port"] as? Int == 53317)
    #expect(object["protocol"] as? String == "https")
    #expect(object["announce"] as? Bool == true)
    #expect(LocalSendCodec.decodeAnnouncement(data) == device)
    let reply = try #require(LocalSendCodec.announcement(for: device, announce: false))
    #expect(LocalSendCodec.decodeAnnouncement(reply)?.announce == false)
  }

  @Test func decodesAnAnnouncementFromAnotherImplementation() {
    let json = #"{"alias":"Pixel","version":"2.1","deviceModel":"Google","deviceType":"mobile","fingerprint":"f00","port":53317,"protocol":"http","download":false,"announce":true,"extra":1}"#
    let peer = LocalSendCodec.decodeAnnouncement(Data(json.utf8))
    #expect(peer?.alias == "Pixel" && peer?.isHTTPS == false && peer?.symbol == "iphone")
  }

  @Test func rejectsMalformedOrUnsupportedDatagrams() {
    #expect(LocalSendCodec.decodeAnnouncement(Data("not json".utf8)) == nil)
    #expect(LocalSendCodec.decodeAnnouncement(Data(#"{"alias":"x","version":"1.0","fingerprint":"a","port":1,"protocol":"http"}"#.utf8)) == nil)
    #expect(LocalSendCodec.decodeAnnouncement(Data(#"{"alias":"x","version":"2.0","fingerprint":"","port":1,"protocol":"http"}"#.utf8)) == nil)
    #expect(LocalSendCodec.decodeAnnouncement(Data(#"{"alias":"x","version":"2.0","fingerprint":"a","port":0,"protocol":"http"}"#.utf8)) == nil)
    #expect(LocalSendCodec.decodeAnnouncement(Data(#"{"alias":"x","version":"2.0","fingerprint":"a","port":9,"protocol":"ftp"}"#.utf8)) == nil)
    #expect(LocalSendCodec.decodeAnnouncement(Data(repeating: 0x41, count: 5000)) == nil)
  }

  @Test func prepareRequestHasInfoAndFilesKeyedById() throws {
    let meta = LocalSendFileMeta(id: "f1", fileName: "a.png", size: 12, fileType: "image/png", sha256: nil)
    let data = try #require(LocalSendCodec.prepareRequest(sender: device, files: [meta]))
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let files = try #require(object["files"] as? [String: [String: Any]])
    #expect(files["f1"]?["fileName"] as? String == "a.png")
    #expect(files["f1"]?["size"] as? Int == 12)
    let info = try #require(object["info"] as? [String: Any])
    #expect(info["announce"] == nil)
  }

  @Test func uploadPathEncodesQueryValues() {
    let path = LocalSendCodec.uploadPath(sessionId: "s 1", fileId: "f&1", token: "t=1")
    #expect(path.hasPrefix("/api/localsend/v2/upload?"))
    #expect(!path.contains(" ") && !path.contains("f&1"))
  }

  @Test func prepareStatusesMapToErrors() {
    #expect(LocalSendSendError.fromPrepare(status: 200) == nil)
    #expect(LocalSendSendError.fromPrepare(status: 204) == nil)
    #expect(LocalSendSendError.fromPrepare(status: 403) == .rejected)
    #expect(LocalSendSendError.fromPrepare(status: 409) == .busy)
    #expect(LocalSendSendError.fromPrepare(status: 429) == .tooManyRequests)
    #expect(LocalSendSendError.fromPrepare(status: 500) == .server(500))
  }

  @Test func fingerprintComparisonIgnoresCaseButNotContent() {
    #expect(LocalSendCodec.fingerprintMatches(announced: "ABCD", certificateHash: "abcd"))
    #expect(!LocalSendCodec.fingerprintMatches(announced: "abcd", certificateHash: "abce"))
    #expect(!LocalSendCodec.fingerprintMatches(announced: "", certificateHash: ""))
  }

  @Test func fileNamesCannotEscapeTheDownloadsFolder() {
    #expect(LocalSendCodec.safeFileName("../../.ssh/authorized_keys") == "authorized_keys")
    #expect(LocalSendCodec.safeFileName("..\\..\\evil.exe") == "evil.exe")
    #expect(LocalSendCodec.safeFileName("..") == "file")
    #expect(LocalSendCodec.safeFileName("") == "file")
    #expect(LocalSendCodec.safeFileName("photo.jpg") == "photo.jpg")
  }
}

struct LocalSendReceiveSessionTests {
  private let sender = LocalSendDevice(
    alias: "Phone", version: "2.0", deviceModel: nil, deviceType: "mobile", fingerprint: "x", port: 1, protocol: "https", download: nil, announce: nil)
  private let folder = URL(fileURLWithPath: "/tmp/qs-downloads")

  private func make(_ names: [String], existing: Set<String> = []) -> LocalSendReceiveSession {
    var counter = 0
    return LocalSendReceiveSession(
      sender: sender,
      files: names.enumerated().map { LocalSendFileMeta(id: "f\($0.offset)", fileName: $0.element, size: 10, fileType: "x", sha256: nil) },
      folder: folder, exists: { existing.contains($0.lastPathComponent) },
      makeToken: { counter += 1; return "tok\(counter)" }, id: "S")
  }

  @Test func destinationsStayInsideTheFolderAndStayUnique() {
    let session = make(["../../etc/passwd", "a.txt", "a.txt"], existing: ["a.txt"])
    let paths = Set(session.files.values.map(\.destination.path))
    #expect(paths.count == 3)
    #expect(paths.allSatisfy { $0.hasPrefix("/private/tmp/qs-downloads/") || $0.hasPrefix("/tmp/qs-downloads/") })
    #expect(paths.contains { $0.hasSuffix("/a 2.txt") } && paths.contains { $0.hasSuffix("/a 3.txt") })
  }

  @Test func uploadsNeedTheRightSessionFileAndToken() {
    var session = make(["a.txt"])
    #expect(session.destination(sessionId: "other", fileId: "f0", token: "tok1") == .failure(.wrongSession))
    #expect(session.destination(sessionId: "S", fileId: "nope", token: "tok1") == .failure(.unknownFile))
    #expect(session.destination(sessionId: "S", fileId: "f0", token: "tok2") == .failure(.badToken))
    #expect((try? session.destination(sessionId: "S", fileId: "f0", token: "tok1").get()) != nil)
    session.markReceived("f0")
    #expect(session.destination(sessionId: "S", fileId: "f0", token: "tok1") == .failure(.alreadyReceived))
    #expect(session.isComplete && session.receivedCount == 1)
  }
}

struct LocalSendHTTPTests {
  @Test func parsesRequestHeadAndQuery() {
    let raw = "POST /api/localsend/v2/upload?sessionId=a&fileId=b&token=c%20d HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\nhello"
    guard case .head(let head, let consumed) = LocalSendHTTP.parseHead(Data(raw.utf8)) else {
      Issue.record("expected a head")
      return
    }
    #expect(head.method == "POST" && head.path == "/api/localsend/v2/upload")
    #expect(head.query == ["sessionId": "a", "fileId": "b", "token": "c d"])
    #expect(head.contentLength == 5)
    #expect(consumed == raw.utf8.count - 5)
  }

  @Test func waitsForMoreAndRejectsGarbage() {
    #expect(LocalSendHTTP.parseHead(Data("POST /x HTTP/1.1\r\nHost".utf8)) == .needMore)
    #expect(LocalSendHTTP.parseHead(Data("nonsense\r\n\r\n".utf8)) == .invalid)
    #expect(LocalSendHTTP.parseHead(Data(repeating: 0x41, count: 20_000)) == .invalid)
    #expect(LocalSendHTTP.parseHead(Data("GET / HTTP/1.1\r\nbadheader\r\n\r\n".utf8)) == .invalid)
  }

  @Test func responsesCarryLengthAndNoBodyFor204() {
    let json = Data("{}".utf8)
    let ok = String(decoding: LocalSendHTTP.response(status: 200, json: json), as: UTF8.self)
    #expect(ok.hasPrefix("HTTP/1.1 200 OK") && ok.contains("Content-Length: 2") && ok.hasSuffix("{}"))
    let none = String(decoding: LocalSendHTTP.response(status: 204, json: json), as: UTF8.self)
    #expect(none.contains("Content-Length: 0") && !none.contains("{}"))
  }
}

/// End to end on loopback: a real certificate, the HTTPS server, and the client with pinning.
@Suite(.serialized)
struct LocalSendLoopbackTests {
  private final class Box: @unchecked Sendable {
    var session: LocalSendReceiveSession?
    let lock = NSLock()
  }

  @Test func clientDeliversAFileToTheServerAndPinsTheCertificate() async throws {
    let material = try await LocalSendIdentity.load()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qs-ls-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("hello.txt")
    let payload = Data((0..<300_000).map { UInt8($0 % 251) })
    try payload.write(to: source)
    let inbox = folder.appendingPathComponent("inbox")
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

    let me = LocalSendModel.makeDevice(alias: "Test Receiver", fingerprint: material.fingerprint, port: 0)
    let server = LocalSendServer(handlers: Self.handlers(me: me, inbox: inbox))
    let port = try await server.start(identity: material.identity)
    defer { server.stop() }

    var target = me
    target.port = Int(port)
    let sender = LocalSendModel.makeDevice(alias: "Test Sender", fingerprint: "sender", port: 1)
    let client = LocalSendClient(device: target, host: "127.0.0.1", sender: sender)
    try await client.send(files: [source]) { _ in }
    let delivered = inbox.appendingPathComponent("hello.txt")
    let received = try Data(contentsOf: delivered)
    #expect(received == payload)
    #expect(try delivered.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)

    // A device announcing a different fingerprint must not be trusted.
    var impostor = target
    impostor.fingerprint = "0000"
    let wrong = LocalSendClient(device: impostor, host: "127.0.0.1", sender: sender)
    await #expect(throws: LocalSendSendError.certificateMismatch) {
      try await wrong.send(files: [source]) { _ in }
    }
  }

  @Test func receiveOffRefusesUploadsCleanly() async throws {
    let material = try await LocalSendIdentity.load()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qs-ls-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("hello.txt")
    try Data("hi".utf8).write(to: source)

    let me = LocalSendModel.makeDevice(alias: "Test Receiver", fingerprint: material.fingerprint, port: 0)
    var handlers = Self.handlers(me: me, inbox: folder)
    handlers.receiving = { false }
    let server = LocalSendServer(handlers: handlers)
    let port = try await server.start(identity: material.identity)
    defer { server.stop() }
    var target = me
    target.port = Int(port)
    let sender = LocalSendModel.makeDevice(alias: "Test Sender", fingerprint: "sender", port: 1)
    await #expect(throws: LocalSendSendError.rejected) {
      try await LocalSendClient(device: target, host: "127.0.0.1", sender: sender).send(files: [source]) { _ in }
    }
  }

  @Test func aSilentConnectionIsClosedAfterTheIdleTimeout() async throws {
    let material = try await LocalSendIdentity.load()
    let me = LocalSendModel.makeDevice(alias: "Test Receiver", fingerprint: material.fingerprint, port: 0)
    let server = LocalSendServer(handlers: Self.handlers(me: me, inbox: FileManager.default.temporaryDirectory), idleTimeout: 0.3)
    let port = try await server.start(identity: material.identity)
    defer { server.stop() }

    let queue = DispatchQueue(label: "qs-ls-test")
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, queue)
    let connection = NWConnection(
      host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: NWParameters(tls: tls))
    defer { connection.cancel() }
    connection.start(queue: queue)
    // Send nothing. The server must hang up on its own; give up waiting after 5 s.
    let closed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      let finished = Locked(false)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
        if finished.setTrue() { continuation.resume(returning: isComplete || error != nil) }
      }
      queue.asyncAfter(deadline: .now() + 5) { if finished.setTrue() { continuation.resume(returning: false) } }
    }
    #expect(closed)
  }

  /// Upload calls the server saw: destinations handed out and files reported finished.
  private final class UploadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var began = 0
    private var finished: [Bool] = []
    var receiving = true
    func begin() { lock.withLock { began += 1 } }
    func finish(_ ok: Bool) { lock.withLock { finished.append(ok) } }
    var snapshot: (began: Int, finished: [Bool]) { lock.withLock { (began, finished) } }
  }

  /// Sends one raw HTTPS request on loopback and returns the response text (nil after 5 s).
  private static func rawRequest(port: UInt16, _ request: Data) async throws -> String? {
    let queue = DispatchQueue(label: "qs-ls-raw")
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, queue)
    let connection = NWConnection(
      host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: NWParameters(tls: tls))
    defer { connection.cancel() }
    connection.start(queue: queue)
    connection.send(content: request, completion: .contentProcessed { _ in })
    return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
      let finished = Locked(false)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
        if finished.setTrue() { continuation.resume(returning: data.map { String(decoding: $0, as: UTF8.self) }) }
      }
      queue.asyncAfter(deadline: .now() + 5) { if finished.setTrue() { continuation.resume(returning: nil) } }
    }
  }

  private static func uploadHandlers(me: LocalSendDevice, to url: URL, declared: Int64, log: UploadLog) -> LocalSendServerHandlers {
    var handlers = Self.handlers(me: me, inbox: url.deletingLastPathComponent())
    handlers.destination = { _, _, _ in
      log.begin()
      return .success((url, declared))
    }
    handlers.fileFinished = { _, _, ok in log.finish(ok) }
    handlers.receiving = { log.receiving }
    return handlers
  }

  private static func uploadRequest(length: Int, body: String = "") -> Data {
    let path = LocalSendCodec.uploadPath(sessionId: "s", fileId: "f", token: "t")
    return Data("POST \(path) HTTP/1.1\r\nHost: x\r\nContent-Length: \(length)\r\n\r\n\(body)".utf8)
  }

  @Test func anOversizedUploadStillEndsTheUploadItBegan() async throws {
    let material = try await LocalSendIdentity.load()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qs-ls-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let me = LocalSendModel.makeDevice(alias: "Test Receiver", fingerprint: material.fingerprint, port: 0)
    let log = UploadLog()
    let target = folder.appendingPathComponent("big.bin")
    let server = LocalSendServer(handlers: Self.uploadHandlers(me: me, to: target, declared: 1, log: log))
    let port = try await server.start(identity: material.identity)
    defer { server.stop() }

    let response = try await Self.rawRequest(port: port, Self.uploadRequest(length: 10))
    #expect(response?.hasPrefix("HTTP/1.1 413") == true)
    // The refused upload is reported, so the session is not left "uploading" (busy) forever.
    let seen = log.snapshot
    #expect(seen.began == 1 && seen.finished == [false])
    #expect(!FileManager.default.fileExists(atPath: target.path))
  }

  @Test func switchingReceiveOffDuringAnUploadDoesNotKeepTheFile() async throws {
    let material = try await LocalSendIdentity.load()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("qs-ls-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let me = LocalSendModel.makeDevice(alias: "Test Receiver", fingerprint: material.fingerprint, port: 0)
    let log = UploadLog()
    let target = folder.appendingPathComponent("late.txt")
    var handlers = Self.uploadHandlers(me: me, to: target, declared: 5, log: log)
    // "Receive files" goes off once the upload has started.
    handlers.destination = { _, _, _ in
      log.begin()
      log.receiving = false
      return .success((target, 5))
    }
    let server = LocalSendServer(handlers: handlers)
    let port = try await server.start(identity: material.identity)
    defer { server.stop() }

    let response = try await Self.rawRequest(port: port, Self.uploadRequest(length: 5, body: "hello"))
    #expect(response?.hasPrefix("HTTP/1.1 200") == false)
    #expect(!FileManager.default.fileExists(atPath: target.path))
  }

  private static func handlers(me: LocalSendDevice, inbox: URL) -> LocalSendServerHandlers {
    let box = Box()
    return LocalSendServerHandlers(
      info: { me }, peerSeen: { _, _ in },
      prepare: { request, _ in
        let session = LocalSendReceiveSession(sender: request.info, files: Array(request.files.values), folder: inbox)
        box.lock.withLock { box.session = session }
        return .success(LocalSendPrepareResponse(sessionId: session.id, files: session.tokens))
      },
      destination: { id, file, token in
        guard let session = box.lock.withLock({ box.session }) else { return .failure(.forbidden) }
        switch session.destination(sessionId: id, fileId: file, token: token) {
        case .success(let url): return .success((url, session.size(of: file) ?? 0))
        case .failure: return .failure(.forbidden)
        }
      },
      fileFinished: { _, _, _ in }, cancel: { _ in })
  }
}

struct LocalSendLimitsTests {
  private let sender = LocalSendDevice(
    alias: "Phone", version: "2.0", deviceModel: nil, deviceType: "mobile", fingerprint: "x", port: 1, protocol: "https", download: nil, announce: nil)

  @Test func idleAcceptedSessionGoesStaleButNotDuringAnUpload() {
    let start = Date(timeIntervalSince1970: 1_000)
    var session = LocalSendReceiveSession(
      sender: sender, files: [LocalSendFileMeta(id: "f0", fileName: "a.txt", size: 1, fileType: "x", sha256: nil)],
      folder: URL(fileURLWithPath: "/tmp/qs-downloads"), exists: { _ in false }, now: start)
    #expect(!session.isStale(now: start.addingTimeInterval(60), limit: 120))
    #expect(session.isStale(now: start.addingTimeInterval(121), limit: 120))
    session.beginUpload(now: start.addingTimeInterval(100))
    #expect(!session.isStale(now: start.addingTimeInterval(900), limit: 120))
    session.endUpload(now: start.addingTimeInterval(900))
    #expect(!session.isStale(now: start.addingTimeInterval(1_000), limit: 120))
    #expect(session.isStale(now: start.addingTimeInterval(1_021), limit: 120))
  }

  @Test func declinedAddressWaitsBeforeAnotherPrompt() {
    let now = Date(timeIntervalSince1970: 1_000)
    var limiter = LocalSendPromptLimiter(cooldown: 30)
    #expect(limiter.allows("10.0.0.2", now: now))
    limiter.recordDecline("10.0.0.2", now: now)
    #expect(!limiter.allows("10.0.0.2", now: now.addingTimeInterval(10)))
    #expect(limiter.allows("10.0.0.3", now: now.addingTimeInterval(10)))
    #expect(limiter.allows("10.0.0.2", now: now.addingTimeInterval(31)))
  }

  @Test func aSenderHangingUpOnceCanAskAgainButNotOverAndOver() {
    let now = Date(timeIntervalSince1970: 1_000)
    var limiter = LocalSendPromptLimiter(cooldown: 30)
    limiter.recordWithdrawal("10.0.0.2", now: now)
    #expect(limiter.allows("10.0.0.2", now: now.addingTimeInterval(1)))
    limiter.recordWithdrawal("10.0.0.2", now: now.addingTimeInterval(2))
    #expect(!limiter.allows("10.0.0.2", now: now.addingTimeInterval(3)))
    #expect(limiter.allows("10.0.0.2", now: now.addingTimeInterval(33)))
  }

  @Test func connectionGateCapsConcurrentConnections() {
    let gate = LocalSendConnectionGate(limit: 2)
    #expect(gate.enter() && gate.enter())
    #expect(!gate.enter())
    gate.leave()
    #expect(gate.enter())
  }

  @Test func quarantineMarksAReceivedFile() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("qs-q-\(UUID().uuidString).command")
    try Data("echo hi".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    LocalSendConnectionHandler.quarantine(url)
    let values = try url.resourceValues(forKeys: [.quarantinePropertiesKey])
    #expect(values.quarantineProperties != nil)
  }
}

/// The receive decisions of the model, with the Accept/Decline alert replaced by a closure.
@MainActor
@Suite(.serialized)
struct LocalSendModelTests {
  private let sender = LocalSendDevice(
    alias: "Phone", version: "2.0", deviceModel: nil, deviceType: "mobile", fingerprint: "x", port: 1, protocol: "https", download: nil, announce: nil)

  private func settings(receive: Bool = true) -> AppSettings {
    let settings = AppSettings(defaults: UserDefaults(suiteName: "qs-localsend-\(UUID().uuidString)")!)
    settings.localSendEnabled = true
    settings.localSendReceiveEnabled = receive
    return settings
  }

  private var request: LocalSendPrepareRequest {
    LocalSendPrepareRequest(
      info: sender, files: ["f0": LocalSendFileMeta(id: "f0", fileName: "a.txt", size: 1, fileType: "x", sha256: nil)])
  }

  private func isSuccess(_ result: Result<LocalSendPrepareResponse, LocalSendStatus>) -> Bool {
    if case .success = result { return true }
    return false
  }

  @Test func stopWhileStartingLeavesItStopped() async {
    let model = LocalSendModel(settings: settings())
    let starting = Task { await model.start() }
    await Task.yield()
    model.stop()
    await starting.value
    #expect(!model.isRunning)
    model.stop()
  }

  @Test func secondSenderIsBusyWhileTheFirstPromptIsOpen() async throws {
    var asked = 0
    let model = LocalSendModel(settings: settings()) { _, _ in
      asked += 1
      try? await Task.sleep(for: .milliseconds(300))
      return true
    }
    async let first = model.prepare(request, from: "10.0.0.2")
    try await Task.sleep(for: .milliseconds(50))
    let second = await model.prepare(request, from: "10.0.0.3")
    #expect(second == .failure(.conflict))
    #expect(isSuccess(await first))
    #expect(asked == 1)
  }

  @Test func anAbandonedSessionNoLongerBlocksNewSenders() async {
    var now = Date(timeIntervalSince1970: 1_000)
    let model = LocalSendModel(settings: settings()) { _, _ in true }
    model.clock = { now }
    #expect(isSuccess(await model.prepare(request, from: "10.0.0.2")))
    #expect(await model.prepare(request, from: "10.0.0.3") == .failure(.conflict))
    now = now.addingTimeInterval(LocalSendModel.sessionIdleLimit + 1)
    #expect(isSuccess(await model.prepare(request, from: "10.0.0.3")))
  }

  @Test func aDeclinedSenderCannotPromptAgainRightAway() async {
    var asked = 0
    let model = LocalSendModel(settings: settings()) { _, _ in
      asked += 1
      return false
    }
    #expect(await model.prepare(request, from: "10.0.0.2") == .failure(.forbidden))
    #expect(await model.prepare(request, from: "10.0.0.2") == .failure(.tooMany))
    #expect(asked == 1)
  }

  @Test func aSenderThatCancelledCanResendAtOnce() async {
    var asked = 0
    let model = LocalSendModel(settings: settings()) { _, _ in
      asked += 1
      try? await Task.sleep(for: .seconds(5))
      return false
    }
    // The phone cancels while the alert is up (the server cancels the prepare task).
    let first = Task { await model.prepare(request, from: "10.0.0.2") }
    try? await Task.sleep(for: .milliseconds(50))
    first.cancel()
    #expect(await first.value == .failure(.forbidden))
    // Its immediate re-send asks again instead of getting "too many requests".
    let second = Task { await model.prepare(request, from: "10.0.0.2") }
    try? await Task.sleep(for: .milliseconds(50))
    second.cancel()
    _ = await second.value
    #expect(asked == 2)
  }

  @Test func receiveOffRefusesWithoutAsking() async {
    var asked = 0
    let model = LocalSendModel(settings: settings(receive: false)) { _, _ in
      asked += 1
      return true
    }
    #expect(await model.prepare(request, from: "10.0.0.2") == .failure(.forbidden))
    #expect(!model.acceptsFiles)
    #expect(asked == 0)
  }
}
