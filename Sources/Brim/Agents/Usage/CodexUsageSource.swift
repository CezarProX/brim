import Foundation

/// What spending a banked Codex reset did, as `account/rateLimitResetCredit/consume` reports it.
enum CodexResetOutcome: Equatable {
  case reset, nothingToReset, noCredit, alreadyRedeemed, unknown
  /// Brim could not ask Codex at all.
  case failed

  var message: String {
    switch self {
    case .reset: L10n.tr("Codex limits reset")
    case .nothingToReset: L10n.tr("Nothing to reset yet")
    case .noCredit: L10n.tr("No banked resets left")
    case .alreadyRedeemed: L10n.tr("That reset was already used")
    case .unknown: L10n.tr("Codex returned an unknown reset result.")
    case .failed: L10n.tr("Codex could not be asked.")
    }
  }
}

/// The JSON-RPC lines Brim exchanges with `codex app-server`, and how their answers read. Codex answers
/// with its own sign-in; Brim never sees a token.
enum CodexUsageProtocol {
  static func handshake() -> [Data] {
    [
      line(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "brim", "title": "Brim", "version": "1"]]]),
      line(["method": "initialized"]),
    ]
  }

  static func readRateLimits(id: Int) -> Data { line(["id": id, "method": "account/rateLimits/read"]) }

  static func consumeReset(id: Int, idempotencyKey: String) -> Data {
    line(["id": id, "method": "account/rateLimitResetCredit/consume", "params": ["idempotencyKey": idempotencyKey]])
  }

  private static func line(_ object: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
  }

  /// `rateLimitsByLimitId.codex` (else the single-bucket `rateLimits`); windows are named by their length.
  static func usage(fromResult result: [String: Any]) -> AgentPlanUsage? {
    let bucket = ((result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]) ?? (result["rateLimits"] as? [String: Any])
    guard let bucket else { return nil }
    let windows = ["primary", "secondary"].compactMap { key -> AgentUsageWindow? in
      guard let window = bucket[key] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue,
        let minutes = (window["windowDurationMins"] as? NSNumber)?.intValue
      else { return nil }
      let reset = (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
      return AgentUsageWindow(kind: .init(minutes: minutes), usedFraction: used / 100, resetsAt: reset)
    }
    let credits = ((result["rateLimitResetCredits"] as? [String: Any])?["availableCount"] as? NSNumber)?.intValue
    return AgentPlanUsage(windows: windows, resetCredits: credits)
  }

  /// The `rate_limits` Codex writes on `token_count` events in its session logs: the fallback when the
  /// app server can't be reached. Only the `codex` bucket counts.
  static func usage(logLines lines: [Data]) -> AgentPlanUsage? {
    var latest: AgentPlanUsage?
    for line in lines {
      guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
        let payload = object["payload"] as? [String: Any], payload["type"] as? String == "token_count",
        let limits = payload["rate_limits"] as? [String: Any], (limits["limit_id"] as? String ?? "codex") == "codex"
      else { continue }
      let windows = ["primary", "secondary"].compactMap { key -> AgentUsageWindow? in
        guard let window = limits[key] as? [String: Any], let used = (window["used_percent"] as? NSNumber)?.doubleValue,
          let minutes = (window["window_minutes"] as? NSNumber)?.intValue
        else { return nil }
        let reset = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return AgentUsageWindow(kind: .init(minutes: minutes), usedFraction: used / 100, resetsAt: reset)
      }
      if !windows.isEmpty { latest = AgentPlanUsage(windows: windows) }
    }
    return latest
  }

  static func outcome(fromResult result: [String: Any]) -> CodexResetOutcome {
    switch result["outcome"] as? String {
    case "reset": .reset
    case "nothingToReset": .nothingToReset
    case "noCredit": .noCredit
    case "alreadyRedeemed": .alreadyRedeemed
    default: .unknown
    }
  }

  static func state(forError error: [String: Any]) -> AgentUsageState {
    let message = (error["message"] as? String ?? "").lowercased()
    let signIn = ["auth", "login", "logged in", "sign in", "signed in", "unauthorized", "401"]
    if signIn.contains(where: message.contains) { return .signedOut }
    return .unavailable(L10n.tr("Codex could not be asked for its usage."))
  }
}

/// One short conversation with `codex app-server`: handshake, one request, its answer, then the process
/// is stopped. Nothing else is sent.
enum CodexAppServer {
  enum Failure: Error, Equatable { case notFound, launch, timeout, closed }

  /// A Mac app doesn't get the shell's PATH, so the usual install folders are tried too.
  static func locate(
    home: URL, environment: [String: String], system: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
    extra: [String] = ["/Applications/Codex.app/Contents/Resources/codex"]
  ) -> URL? {
    let pathFolders = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    let folders = pathFolders + system + [".local/bin", ".npm-global/bin", ".bun/bin"].map { home.appendingPathComponent($0).path }
    let candidates = folders.map { URL(fileURLWithPath: $0).appendingPathComponent("codex").path } + extra
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
  }

  /// Sends the handshake and `request`, and returns the reply carrying `requestID` (`result` or `error`).
  static func exchange(executable: URL, request: Data, requestID: Int, timeout: TimeInterval) async throws -> [String: Any] {
    let process = Process()
    process.executableURL = executable
    process.arguments = ["app-server"]
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let reply = ReplyBox()
    let reader = LineReader { line in
      guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
        (object["id"] as? NSNumber)?.intValue == requestID, object["method"] == nil
      else { return }
      reply.finish(.success(object))
    }
    output.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        reply.finish(.failure(Failure.closed))
      } else {
        reader.append(data)
      }
    }
    // A server that already quit must not kill Brim with SIGPIPE when the request is written.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    do { try process.run() } catch { throw Failure.launch }
    let payload = (CodexUsageProtocol.handshake() + [request]).reduce(into: Data()) { $0.append($1); $0.append(0x0A) }
    try? input.fileHandleForWriting.write(contentsOf: payload)
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { reply.finish(.failure(Failure.timeout)) }
    defer {
      output.fileHandleForReading.readabilityHandler = nil
      try? input.fileHandleForWriting.close()
      if process.isRunning { process.terminate() }
    }
    return try await reply.value()
  }

  /// Codex's plan windows and banked resets.
  static func readUsage(executable: URL, timeout: TimeInterval = 20) async -> AgentUsageState {
    do {
      let reply = try await exchange(executable: executable, request: CodexUsageProtocol.readRateLimits(id: 2), requestID: 2, timeout: timeout)
      if let error = reply["error"] as? [String: Any] { return CodexUsageProtocol.state(forError: error) }
      guard let result = reply["result"] as? [String: Any], let usage = CodexUsageProtocol.usage(fromResult: result) else {
        return .unavailable(L10n.tr("Codex reported no usage windows for this account."))
      }
      return .ready(usage)
    } catch {
      return .unavailable(L10n.tr("Codex could not be asked for its usage."))
    }
  }

  /// Spends one banked reset. Only called from the user's own confirmed tap.
  /// `idempotencyKey` names one logical attempt: a retry after a timeout reuses it, so Codex never spends two.
  static func consumeReset(executable: URL, idempotencyKey: String, timeout: TimeInterval = 20) async -> CodexResetOutcome {
    let request = CodexUsageProtocol.consumeReset(id: 2, idempotencyKey: idempotencyKey)
    guard let reply = try? await exchange(executable: executable, request: request, requestID: 2, timeout: timeout),
      let result = reply["result"] as? [String: Any]
    else { return .failed }
    return CodexUsageProtocol.outcome(fromResult: result)
  }

  /// Splits the server's output into lines.
  private final class LineReader: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    private let onLine: (Data) -> Void

    init(onLine: @escaping (Data) -> Void) { self.onLine = onLine }

    func append(_ data: Data) {
      let lines: [Data] = lock.withLock {
        buffer.append(data)
        var found: [Data] = []
        while let end = buffer.firstIndex(of: 0x0A) {
          found.append(buffer[buffer.startIndex..<end])
          buffer.removeSubrange(buffer.startIndex...end)
        }
        return found
      }
      lines.forEach(onLine)
    }
  }

  /// The first outcome wins: the reply, the server closing, or the timeout.
  private final class ReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var outcome: Result<[String: Any], Error>?
    private var waiter: CheckedContinuation<[String: Any], Error>?

    func finish(_ result: Result<[String: Any], Error>) {
      let resume: CheckedContinuation<[String: Any], Error>? = lock.withLock {
        guard outcome == nil else { return nil }
        outcome = result
        defer { waiter = nil }
        return waiter
      }
      resume?.resume(with: result)
    }

    func value() async throws -> [String: Any] {
      try await withCheckedThrowingContinuation { continuation in
        let ready: Result<[String: Any], Error>? = lock.withLock {
          if let outcome { return outcome }
          waiter = continuation
          return nil
        }
        if let ready { continuation.resume(with: ready) }
      }
    }
  }
}

/// Codex's usage: the app server first, the newest session log when the server can't be reached.
enum CodexUsageSource {
  static func fetch(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    environment: [String: String] = ProcessInfo.processInfo.environment) async -> AgentUsageState {
    if let codex = CodexAppServer.locate(home: home, environment: environment) {
      let state = await CodexAppServer.readUsage(executable: codex)
      if case .unavailable = state, let logged = fromLogs(home: home) { return .ready(logged) }
      return state
    }
    return fromLogs(home: home).map { .ready($0) } ?? .unavailable(L10n.tr("Codex is not installed."))
  }

  static func consumeReset(idempotencyKey: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           environment: [String: String] = ProcessInfo.processInfo.environment) async -> CodexResetOutcome {
    guard let codex = CodexAppServer.locate(home: home, environment: environment) else { return .failed }
    return await CodexAppServer.consumeReset(executable: codex, idempotencyKey: idempotencyKey)
  }

  private static func fromLogs(home: URL) -> AgentPlanUsage? {
    let files = AgentSessionFiles.recent(in: home.appendingPathComponent(".codex/sessions"), within: AgentUsageMath.windowLength, now: .now)
    guard let newest = files.max(by: { $0.modified < $1.modified }) else { return nil }
    return CodexUsageProtocol.usage(logLines: CodingAgentModel.tail(of: newest.url, bytes: 256 * 1024))?.current(now: .now)
  }
}
