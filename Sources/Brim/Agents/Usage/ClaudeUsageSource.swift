import Foundation

/// Claude Code's own sign-in on this Mac. Brim only reads it, to ask Anthropic for this account's plan
/// usage; the token is never logged, stored or sent anywhere but `api.anthropic.com`, and the refresh
/// token is never used (refreshing would rotate it under Claude Code).
struct ClaudeCredentials {
  let accessToken: String
  let expiresAt: Date?

  func isExpired(now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

  /// `{"claudeAiOauth": {"accessToken": …, "expiresAt": <ms>}}`, as Claude Code stores it.
  static func parse(_ data: Data) -> ClaudeCredentials? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let oauth = object["claudeAiOauth"] as? [String: Any],
      let token = oauth["accessToken"] as? String, !token.isEmpty
    else { return nil }
    let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    return ClaudeCredentials(accessToken: token, expiresAt: expires)
  }

  /// Where Claude Code keeps credentials when it doesn't use the keychain.
  static func fileURL(home: URL, environment: [String: String]) -> URL {
    let folder = environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
    return folder.appendingPathComponent(".credentials.json")
  }

  /// The credentials file first, then the keychain item Claude Code writes. The keychain is read through
  /// `/usr/bin/security`, the tool Claude Code itself writes the item with, so macOS doesn't ask again.
  static func load(home: URL, environment: [String: String]) -> ClaudeCredentials? {
    if let data = try? Data(contentsOf: fileURL(home: home, environment: environment)), let credentials = parse(data) {
      return credentials
    }
    return keychain()
  }

  private static func keychain() -> ClaudeCredentials? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    // A keychain prompt nobody answers must not stall usage: give up after a few seconds.
    DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return parse(data)
  }
}

/// Claude's 5-hour and weekly windows from Anthropic's OAuth usage endpoint, the figures Claude Code's
/// own `/usage` shows.
enum ClaudeUsageSource {
  static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

  private static let iso: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  private static let isoWhole = ISO8601DateFormatter()

  /// `five_hour` and `seven_day`, each `{"utilization": 0…100, "resets_at": ISO date}` or null. A null window
  /// is absent, not empty: no bar is drawn for it.
  static func parse(_ data: Data) -> AgentPlanUsage? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      object.keys.contains("five_hour") || object.keys.contains("seven_day")
    else { return nil }
    let windows: [AgentUsageWindow] = [("five_hour", AgentUsageWindow.Kind.fiveHour), ("seven_day", .weekly)].compactMap { key, kind in
      guard let window = object[key] as? [String: Any], let utilization = (window["utilization"] as? NSNumber)?.doubleValue else {
        return nil
      }
      let reset = (window["resets_at"] as? String).flatMap { iso.date(from: $0) ?? isoWhole.date(from: $0) }
      return AgentUsageWindow(kind: kind, usedFraction: utilization / 100, resetsAt: reset)
    }
    return AgentPlanUsage(windows: windows)
  }

  static func state(status: Int, body: Data) -> AgentUsageState {
    switch status {
    case 200: return parse(body).map { .ready($0) } ?? .unavailable(L10n.tr("Claude answered in a way Brim does not understand."))
    case 401, 403: return .signedOut
    case 429: return .unavailable(L10n.tr("Claude is limiting requests. Try again in a moment."))
    default: return .unavailable(L10n.tr("Claude did not return its usage."))
    }
  }

  /// One read for the signed-in account. Only this host is contacted, redirects are refused.
  static func fetch(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    environment: [String: String] = ProcessInfo.processInfo.environment) async -> AgentUsageState {
    guard let credentials = ClaudeCredentials.load(home: home, environment: environment), !credentials.isExpired(now: .now) else {
      return .signedOut
    }
    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
    request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    do {
      let (data, response) = try await session.data(for: request)
      return state(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    } catch let error as URLError where error.code == .notConnectedToInternet {
      return .unavailable(L10n.tr("Connect to the internet to refresh usage."))
    } catch {
      return .unavailable(L10n.tr("Claude did not return its usage."))
    }
  }

  /// The bearer token must never follow a redirect to another host.
  private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
  }
}
