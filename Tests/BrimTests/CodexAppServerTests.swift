import Foundation
import Testing

@testable import Brim

/// The `codex app-server` exchange, run against small stand-in scripts instead of the real CLI.
struct CodexAppServerTests {
  private func script(_ body: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("codex-fake-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("codex")
    try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
  }

  @Test func answersTheRequestPastNotifications() async throws {
    let fake = try script(
      #"""
      read init; read initialized; read request
      case "$request" in *rateLimits/read*) ;; *) exit 3 ;; esac
      echo '{"id":1,"result":{"userAgent":"x"}}'
      echo '{"method":"account/rateLimits/updated","params":{}}'
      echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":7,"windowDurationMins":300,"resetsAt":1796354614}}}}'
      sleep 5
      """#)
    let started = Date()
    let reply = try await CodexAppServer.exchange(
      executable: fake, request: CodexUsageProtocol.readRateLimits(id: 2), requestID: 2, timeout: 5)
    #expect(Date().timeIntervalSince(started) < 4, "the server is stopped once it has answered")
    let result = try #require(reply["result"] as? [String: Any])
    #expect(CodexUsageProtocol.usage(fromResult: result)?.fiveHour?.remainingPercent == 93)
  }

  @Test func aSilentServerTimesOut() async throws {
    let fake = try script("sleep 10\n")
    let started = Date()
    await #expect(throws: CodexAppServer.Failure.timeout) {
      _ = try await CodexAppServer.exchange(executable: fake, request: CodexUsageProtocol.readRateLimits(id: 2), requestID: 2, timeout: 0.5)
    }
    #expect(Date().timeIntervalSince(started) < 3)
  }

  @Test func aServerThatQuitsIsReported() async throws {
    let fake = try script("exit 1\n")
    await #expect(throws: CodexAppServer.Failure.closed) {
      _ = try await CodexAppServer.exchange(executable: fake, request: CodexUsageProtocol.readRateLimits(id: 2), requestID: 2, timeout: 5)
    }
  }

  @Test func findsCodexWithoutTheShellPath() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("codex-home-\(UUID().uuidString)")
    let bin = home.appendingPathComponent(".local/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let codex = bin.appendingPathComponent("codex")
    try "#!/bin/sh\n".write(to: codex, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
    let found = CodexAppServer.locate(home: home, environment: ["PATH": "/nonexistent"], system: [], extra: [])
    #expect(found?.path == codex.path)
    #expect(CodexAppServer.locate(home: home.appendingPathComponent("none"), environment: [:], system: [], extra: []) == nil)
  }
}
