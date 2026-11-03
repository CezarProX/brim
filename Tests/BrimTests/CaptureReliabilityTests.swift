import AppKit
import Foundation
import Testing

@testable import Brim

/// The capture pipeline's failure paths: hung requests, missing folders, off-screen selections.
@MainActor
struct CaptureReliabilityTests {
  /// A request that ignores cancellation and answers far too late (a ScreenCaptureKit call that
  /// hangs) must not hold the caller past the deadline.
  @Test func deadlineReturnsEvenWhenTheRequestIgnoresCancellation() async {
    let started = Date()
    await #expect(throws: AsyncDeadline.TimedOut.self) {
      try await AsyncDeadline.run(seconds: 0.1) { () async throws -> Int in
        let end = Date().addingTimeInterval(2)
        while Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        return 1
      }
    }
    #expect(Date().timeIntervalSince(started) < 1)
  }

  @Test func deadlinePassesThroughAnswersAndErrors() async throws {
    let value = try await AsyncDeadline.run(seconds: 5) { 42 }
    #expect(value == 42)
    struct Failure: Error {}
    await #expect(throws: Failure.self) {
      try await AsyncDeadline.run(seconds: 5) { () async throws -> Int in throw Failure() }
    }
  }

  @Test func saveFolderMustExist() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QS-Save-\(UUID().uuidString)")
    #expect(!SaveFolder.isAvailable(folder))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(SaveFolder.isAvailable(folder))
    let file = folder.appendingPathComponent("file.txt")
    try Data("x".utf8).write(to: file)
    #expect(!SaveFolder.isAvailable(file))
  }
}
