import AVFoundation
import Foundation
import Testing

@testable import Brim

/// The Messages send script is compiled here (osacompile, against Messages' own dictionary) and its
/// prelude is run with a harmless ending; the Messages part is never executed, so nothing is sent.
@Suite struct MessagesSendScriptTests {
  private func compile(_ lines: [String]) -> (status: Int32, error: String) {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("brim-\(UUID().uuidString).scpt")
    defer { try? FileManager.default.removeItem(at: out) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
    process.arguments = ["-o", out.path] + lines.flatMap { ["-e", $0] }
    let err = Pipe()
    process.standardError = err
    do { try process.run() } catch { return (-1, "\(error)") }
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
  }

  @Test func theScriptCompilesAgainstMessagesDictionary() {
    let result = compile(MessagesReply.scriptLines)
    #expect(result.status == 0, "osacompile: \(result.error)")
  }

  @Test func handlesAreTellableFromNames() {
    #expect(MessagesReply.isHandle("+40 712 345 678"))
    #expect(MessagesReply.isHandle("(555) 123-4567"))
    #expect(MessagesReply.isHandle("sam@example.com"))
    #expect(!MessagesReply.isHandle("Sam"))
    #expect(!MessagesReply.isHandle("Sam Smith"))
    #expect(!MessagesReply.isHandle("Beach crew 2"))
    #expect(!MessagesReply.isHandle("@sam"))
    #expect(!MessagesReply.isHandle("12"))
  }

  @Test func onlyAHandleUnlocksTheBuddyFallback() {
    let file = URL(fileURLWithPath: "/tmp/a b.caf")
    #expect(MessagesReply.arguments(recipient: "Sam", text: "hi").suffix(3) == ["--", "Sam", "hi"])
    #expect(MessagesReply.arguments(recipient: "+40712345678", text: "hi").suffix(5)
      == ["--", "+40712345678", "hi", "text", "handle"])
    #expect(MessagesReply.arguments(recipient: "Sam", file: file).suffix(4) == ["--", "Sam", file.path, "file"])
    #expect(MessagesReply.arguments(recipient: "sam@example.com", file: file).suffix(5)
      == ["--", "sam@example.com", file.path, "file", "handle"])
  }

  /// The buddy path sends `payload` (the file reference for an attachment), never the raw text.
  @Test func theBuddyFallbackSendsThePayloadAndConfirmsAFile() throws {
    let lines = MessagesReply.scriptLines
    let fallback = try #require(lines.firstIndex(of: "if not byHandle then error \"No conversation found for \" & target number 1"))
    let buddy = Array(lines[fallback...])
    let send = try #require(buddy.firstIndex(of: "send payload to b"))
    #expect(buddy[send - 1] == "set b to participant target of a")
    #expect(buddy[send + 1] == "if isFile then my confirmFile(fileName, known)")
    #expect(!lines.contains { $0.hasPrefix("send theText") })
    #expect(lines.filter { $0 == "if isFile then my confirmFile(fileName, known)" }.count == 2)
    // Automation denied and a failed transfer are not swallowed by the per-account try.
    #expect(buddy.contains("if n is -1743 or n is 2 then error msg number n"))
  }

  @Test func preludeReadsKindAndHandleFlags() {
    let probe = MessagesReply.preludeLines + [
      "return (class of payload as text) & \"|\" & (isFile as text) & \"|\" & (byHandle as text)", "end run",
    ]
    let file = URL(fileURLWithPath: "/tmp/x y.caf")
    let byName = MessagesReply.runCapturing(arguments: MessagesReply.arguments(recipient: "Sam", file: file, lines: probe))
    #expect(byName == .success("«class furl»|true|false"))
    let byHandle = MessagesReply.runCapturing(
      arguments: MessagesReply.arguments(recipient: "+40712345678", file: file, lines: probe))
    #expect(byHandle == .success("«class furl»|true|true"))
    let text = MessagesReply.runCapturing(
      arguments: MessagesReply.arguments(recipient: "+40712345678", text: "hello", lines: probe))
    #expect(text == .success("text|false|true"))
  }

  /// Both voice formats encode and read back here (AVAudioFile uses the same encoders the recorder does).
  @Test func voiceFormatsEncodeAndPlayBack() throws {
    #expect(VoiceNoteFormat.order(override: nil) == [.opusCAF, .aacM4A])
    #expect(VoiceNoteFormat.order(override: "M4A") == [.aacM4A, .opusCAF])
    for format in VoiceNoteFormat.allCases {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).\(format.fileExtension)")
      defer { try? FileManager.default.removeItem(at: url) }
      do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = file.processingFormat.sampleRate
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(rate)))
        buffer.frameLength = AVAudioFrameCount(rate)
        for index in 0..<Int(buffer.frameLength) {
          buffer.floatChannelData![0][index] = Float(sin(Double(index) * 0.06) * 0.3)
        }
        try file.write(from: buffer)
      }
      let player = try AVAudioPlayer(contentsOf: url)
      #expect(abs(player.duration - 1) < 0.1, "\(format)")
    }
  }

  @Test func failuresMapToClearBannerLines() {
    #expect(ReplyError.fromMessages(.scriptFailed("execution error: Not authorized to send Apple events to Messages. (-1743)"))
      == .messagesAutomationDenied)
    #expect(ReplyError.fromMessages(.scriptFailed("execution error: No conversation found for Sam (1)"))
      == .messagesConversationMissing)
    #expect(ReplyError.fromMessages(.scriptFailed("execution error: Messages couldn't send the file (2)"))
      == .messagesFileNotSent)
    #expect(ReplyError.fromMessages(.timedOut) == .messagesTimedOut)
    #expect(ReplyError.fromMessages(.scriptFailed("execution error: Messages got an error: boom (-1708)")) == .failed)
    for error in [ReplyError.messagesFileNotSent, .messagesTimedOut, .messagesAutomationDenied] {
      #expect(!error.message.isEmpty)
    }
  }
}
