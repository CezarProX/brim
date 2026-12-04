import Foundation
import Testing

@testable import Brim

/// What Brim reads from each agent's own usage answer. The fixtures follow responses captured on this Mac
/// (account details removed).
struct AgentUsageSourceTests {
  private let now = Date(timeIntervalSince1970: 1_796_300_000)

  // MARK: Claude

  @Test func claudeReadsFiveHourAndWeeklyAndTreatsNullAsAbsent() throws {
    let body = Data(
      #"""
      {"five_hour":null,
       "seven_day":{"utilization":29.0,"resets_at":"2026-12-08T18:59:59.797767+00:00","limit_dollars":null},
       "seven_day_opus":null,"limits":[{"kind":"weekly_all","percent":29}]}
      """#.utf8)
    let usage = try #require(ClaudeUsageSource.parse(body))
    #expect(usage.fiveHour == nil)
    let weekly = try #require(usage.weekly)
    #expect(abs(weekly.usedFraction - 0.29) < 0.0001)
    let expected = ISO8601DateFormatter().date(from: "2026-12-08T18:59:59Z")!.addingTimeInterval(0.797767)
    #expect(abs(try #require(weekly.resetsAt).timeIntervalSince(expected)) < 0.01)
    #expect(usage.resetCredits == nil)
  }

  @Test func claudeFiveHourWindowAndResetWithoutFraction() throws {
    let body = Data(#"{"five_hour":{"utilization":100,"resets_at":"2026-12-03T13:24:00Z"},"seven_day":{"utilization":12.5,"resets_at":null}}"#.utf8)
    let usage = try #require(ClaudeUsageSource.parse(body))
    #expect(usage.fiveHour?.isExhausted == true)
    #expect(usage.fiveHour?.resetsAt == Date(timeIntervalSince1970: 1_796_304_240))
    #expect(usage.weekly?.resetsAt == nil)
  }

  @Test func claudeRejectsSomethingThatIsNotAUsageAnswer() {
    #expect(ClaudeUsageSource.parse(Data("[]".utf8)) == nil)
    #expect(ClaudeUsageSource.parse(Data(#"{"error":{"type":"authentication_error"}}"#.utf8)) == nil)
  }

  @Test func claudeCredentialsGiveTheTokenAndItsExpiry() throws {
    let json = Data(#"{"claudeAiOauth":{"accessToken":"tok","refreshToken":"r","expiresAt":1796310000000,"subscriptionType":"max"}}"#.utf8)
    let credentials = try #require(ClaudeCredentials.parse(json))
    #expect(credentials.accessToken == "tok")
    #expect(credentials.expiresAt == Date(timeIntervalSince1970: 1_796_310_000))
    #expect(!credentials.isExpired(now: now))
    #expect(credentials.isExpired(now: Date(timeIntervalSince1970: 1_796_310_001)))
    #expect(ClaudeCredentials.parse(Data(#"{"claudeAiOauth":{}}"#.utf8)) == nil)
    #expect(ClaudeCredentials.parse(Data("not json".utf8)) == nil)
  }

  @Test func claudeCredentialsFileHonorsTheConfigFolder() {
    let home = URL(fileURLWithPath: "/Users/demo")
    #expect(ClaudeCredentials.fileURL(home: home, environment: [:]).path == "/Users/demo/.claude/.credentials.json")
    #expect(ClaudeCredentials.fileURL(home: home, environment: ["CLAUDE_CONFIG_DIR": "/tmp/cc"]).path == "/tmp/cc/.credentials.json")
  }

  @Test func claudeStatusCodesMapToStates() {
    #expect(ClaudeUsageSource.state(status: 401, body: Data()) == .signedOut)
    #expect(ClaudeUsageSource.state(status: 403, body: Data()) == .signedOut)
    if case .unavailable = ClaudeUsageSource.state(status: 429, body: Data()) {} else { Issue.record("429 should be unavailable") }
    #expect(ClaudeUsageSource.state(status: 200, body: Data(#"{"five_hour":{"utilization":7,"resets_at":null}}"#.utf8))
      == .ready(AgentPlanUsage(windows: [AgentUsageWindow(kind: .fiveHour, usedFraction: 0.07, resetsAt: nil)])))
  }

  // MARK: Codex

  private let codexResult: [String: Any] = [
    "rateLimits": [
      "limitId": "codex",
      "primary": ["usedPercent": 7, "windowDurationMins": 300, "resetsAt": 1_796_354_614],
      "secondary": ["usedPercent": 30, "windowDurationMins": 10080, "resetsAt": 1_796_941_414],
    ],
    "rateLimitsByLimitId": [
      "codex": [
        "limitId": "codex",
        "primary": ["usedPercent": 7, "windowDurationMins": 300, "resetsAt": 1_796_354_614],
        "secondary": ["usedPercent": 30, "windowDurationMins": 10080, "resetsAt": 1_796_941_414],
      ],
    ],
    "rateLimitResetCredits": ["availableCount": 2, "credits": []],
  ]

  @Test func codexWindowsAreLabelledByTheirLengthNotTheirSlot() throws {
    var result = codexResult
    // Swapped slots must still come out as 5-hour and weekly.
    result["rateLimitsByLimitId"] = [
      "codex": [
        "primary": ["usedPercent": 30, "windowDurationMins": 10080, "resetsAt": 1_796_941_414],
        "secondary": ["usedPercent": 7, "windowDurationMins": 300, "resetsAt": 1_796_354_614],
      ],
    ]
    let usage = try #require(CodexUsageProtocol.usage(fromResult: result))
    #expect(usage.fiveHour?.remainingPercent == 93)
    #expect(usage.weekly?.remainingPercent == 70)
    #expect(usage.fiveHour?.resetsAt == Date(timeIntervalSince1970: 1_796_354_614))
    #expect(usage.resetCredits == 2)
  }

  @Test func codexFallsBackToTheSingleBucketView() throws {
    var result = codexResult
    result.removeValue(forKey: "rateLimitsByLimitId")
    result.removeValue(forKey: "rateLimitResetCredits")
    let usage = try #require(CodexUsageProtocol.usage(fromResult: result))
    #expect(usage.windows.count == 2)
    #expect(usage.resetCredits == nil)
  }

  @Test func codexWithoutWindowsHasNoUsage() throws {
    let usage = try #require(CodexUsageProtocol.usage(fromResult: ["rateLimits": ["primary": NSNull(), "secondary": NSNull()]]))
    #expect(usage.windows.isEmpty)
    #expect(CodexUsageProtocol.usage(fromResult: [:]) == nil)
  }

  @Test func codexRequestsAreJSONLines() throws {
    let lines = CodexUsageProtocol.handshake()
    #expect(lines.count == 2)
    let initialize = try #require(try JSONSerialization.jsonObject(with: lines[0]) as? [String: Any])
    #expect(initialize["method"] as? String == "initialize")
    #expect((initialize["params"] as? [String: Any])?["clientInfo"] != nil)
    let consume = try #require(
      try JSONSerialization.jsonObject(with: CodexUsageProtocol.consumeReset(id: 3, idempotencyKey: "k-1")) as? [String: Any])
    #expect(consume["method"] as? String == "account/rateLimitResetCredit/consume")
    #expect((consume["params"] as? [String: Any])?["idempotencyKey"] as? String == "k-1")
    #expect(!lines.contains { $0.contains(UInt8(ascii: "\n")) })
  }

  @Test func codexResetOutcomes() {
    #expect(CodexUsageProtocol.outcome(fromResult: ["outcome": "reset"]) == .reset)
    #expect(CodexUsageProtocol.outcome(fromResult: ["outcome": "nothingToReset"]) == .nothingToReset)
    #expect(CodexUsageProtocol.outcome(fromResult: ["outcome": "noCredit"]) == .noCredit)
    #expect(CodexUsageProtocol.outcome(fromResult: ["outcome": "alreadyRedeemed"]) == .alreadyRedeemed)
    #expect(CodexUsageProtocol.outcome(fromResult: ["outcome": "weird"]) == .unknown)
  }

  @Test func codexErrorsAboutSignInMeanSignedOut() {
    #expect(CodexUsageProtocol.state(forError: ["code": -32600, "message": "codex account authentication required"]) == .signedOut)
    #expect(CodexUsageProtocol.state(forError: ["code": -32603, "message": "Not logged in"]) == .signedOut)
    if case .unavailable = CodexUsageProtocol.state(forError: ["code": -32603, "message": "backend 500"]) {} else {
      Issue.record("other errors are unavailable")
    }
  }

  @Test func codexLogFallbackReadsBothWindows() throws {
    let lines = [
      #"{"payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":99.0,"window_minutes":300,"resets_at":1796251563},"secondary":{"used_percent":15.0,"window_minutes":10080,"resets_at":1796838363}}}}"#,
      #"{"payload":{"type":"token_count","rate_limits":{"limit_id":"premium","primary":null,"secondary":null}}}"#,
    ].map { Data($0.utf8) }
    let usage = try #require(CodexUsageProtocol.usage(logLines: lines))
    #expect(usage.fiveHour?.remainingPercent == 1)
    #expect(usage.weekly?.remainingPercent == 85)
  }
}

/// Reads the real sources for the account signed in on this Mac. Off unless `BRIM_LIVE_USAGE=1`, because it
/// contacts Anthropic and starts `codex app-server`. Prints only window kinds, percentages and reset times.
struct AgentUsageLiveCheck {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["BRIM_LIVE_USAGE"] == "1"))
  func readsTheRealSources() async {
    for (name, state) in [("Claude", await ClaudeUsageSource.fetch(access: .allowed)), ("Codex", await CodexUsageSource.fetch())] {
      switch state {
      case .ready(let usage):
        let windows = usage.windows.map { window in
          "\(window.kind) \(window.remainingPercent)% left, resets \(window.resetsAt.map { "\($0)" } ?? "-")"
        }
        print("LIVE \(name): \(windows.joined(separator: "; ")) credits=\(usage.resetCredits.map(String.init) ?? "-")")
      default:
        print("LIVE \(name): \(state)")
      }
    }
  }
}
