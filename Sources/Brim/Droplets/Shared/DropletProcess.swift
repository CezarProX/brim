import Foundation

/// Runs a short-lived command without a shell, so arguments can never be interpreted as code.
enum DropletProcess {
  struct Result: Sendable {
    let status: Int32
    let output: String
  }

  /// `environment` is added to the inherited one (for values that must not show up in `ps`).
  static func run(
    _ path: String, _ arguments: [String], timeout: TimeInterval = 30, environment: [String: String] = [:]
  ) async -> Result? {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if !environment.isEmpty {
          process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch {
          continuation.resume(returning: nil)
          return
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        continuation.resume(
          returning: Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self)))
      }
    }
  }
}
