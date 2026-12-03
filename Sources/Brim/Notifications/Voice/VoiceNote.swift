// VoiceNote.swift
// Brim
//
// The voice message a reply bar records: the file, how long it is and the levels heard while it was
// recorded (they draw its waveform). `VoiceNoteState` is the recording flow as a pure state machine
// (idle → recording → recorded → sending → sent, with cancel and failures), so every transition is
// unit-tested without a microphone.

import Foundation

struct VoiceNote: Equatable, Sendable {
  let url: URL
  let duration: TimeInterval
  /// 0...1 per metering tick, oldest first.
  let levels: [Double]

  /// Anything shorter is a slip of the finger, not a message.
  static let minimumDuration: TimeInterval = 0.6
  /// Long enough for a real voice note, short enough to stay a quick reply from the island.
  static let maximumDuration: TimeInterval = 120

  /// "0:02", "1:15".
  static func clock(_ seconds: TimeInterval) -> String {
    let whole = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", whole / 60, whole % 60)
  }
}

enum VoiceNoteFailure: Equatable, Sendable {
  case microphoneDenied, tooShort, recorderFailed

  var message: String {
    switch self {
    case .microphoneDenied: return L10n.tr("Allow Brim to use the microphone in System Settings")
    case .tooShort: return L10n.tr("Recording too short to send")
    case .recorderFailed: return L10n.tr("Couldn't record a voice message")
    }
  }
}

enum VoiceNoteState: Equatable, Sendable {
  case idle
  case recording(since: Date)
  case recorded(VoiceNote)
  case sending(VoiceNote)
  case sent(VoiceNote)
  case failed(VoiceNoteFailure)

  enum Event: Equatable, Sendable {
    case start(Date)
    case stopped(VoiceNote)
    case cancel
    case send
    case sendFinished(success: Bool)
    case permissionDenied
    case recorderFailed
  }

  /// The recorder bar replaces the reply field while this is true.
  var isActive: Bool {
    switch self {
    case .recording, .recorded, .sending: return true
    default: return false
    }
  }

  var isBusy: Bool { if case .sending = self { return true } else { return false } }

  var memo: VoiceNote? {
    switch self {
    case .recorded(let memo), .sending(let memo), .sent(let memo): return memo
    default: return nil
    }
  }

  func reduced(_ event: Event) -> VoiceNoteState {
    switch (self, event) {
    case (.idle, .start(let date)), (.failed, .start(let date)), (.sent, .start(let date)):
      return .recording(since: date)
    case (.recording, .stopped(let memo)):
      return memo.duration < VoiceNote.minimumDuration ? .failed(.tooShort) : .recorded(memo)
    case (.recording, .cancel), (.recorded, .cancel):
      return .idle
    case (.recorded(let memo), .send):
      return .sending(memo)
    case (.sending(let memo), .sendFinished(let success)):
      return success ? .sent(memo) : .recorded(memo)
    case (.idle, .permissionDenied), (.failed, .permissionDenied):
      return .failed(.microphoneDenied)
    case (.recording, .recorderFailed), (.idle, .recorderFailed):
      return .failed(.recorderFailed)
    case (.failed, .cancel):
      return .idle
    default:
      return self
    }
  }
}

/// Metering to bar heights.
enum VoiceLevels {
  /// Below this the room is silent; the scale runs from here to 0 dB.
  static let floor: Double = -50

  /// AVAudioRecorder's average power (dBFS) as 0...1.
  static func normalized(power: Double) -> Double {
    guard power.isFinite else { return 0 }
    let clamped = min(0, max(floor, power))
    return (clamped - floor) / -floor
  }

  /// Exactly `count` bars from `levels`: squeezed when there are more (each bar the loudest of its
  /// slice), padded with silence on the left when there are fewer, so a fresh recording grows from the right.
  static func bars(_ levels: [Double], count: Int) -> [Double] {
    guard count > 0 else { return [] }
    guard levels.count > count else { return Array(repeating: 0, count: count - levels.count) + levels }
    let size = Double(levels.count) / Double(count)
    return (0..<count).map { index in
      let start = Int((Double(index) * size).rounded(.down))
      let end = max(start + 1, Int((Double(index + 1) * size).rounded(.down)))
      return levels[start..<min(end, levels.count)].max() ?? 0
    }
  }
}

/// What the banner says once a reply went out: "You: <text>", or the voice message's player row.
enum SentReply: Equatable, Sendable {
  case text(String)
  case audio(VoiceNote)
  case file(name: String)

  var prefix: String { L10n.tr("You") }

  var line: String {
    switch self {
    case .text(let text): return text
    case .audio: return L10n.tr("Audio message")
    case .file(let name): return name
    }
  }
}
