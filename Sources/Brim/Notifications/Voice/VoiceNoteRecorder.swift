// VoiceNoteRecorder.swift
// Brim
//
// Records the reply bar's voice message: asks for the microphone the first time, records Opus in a
// CAF file (AAC .m4a when Opus cannot start, see VoiceNoteFormat) into the Messages outbox, and meters the input 20 times a second for the live waveform. The flow itself
// is `VoiceNoteState`; this class only drives AVAudioRecorder and feeds it events.

import AVFoundation
import Foundation

@MainActor
final class VoiceNoteRecorder: ObservableObject {
  @Published private(set) var state: VoiceNoteState = .idle
  /// Live levels of the recording in progress (0...1, oldest first).
  @Published private(set) var levels: [Double] = []
  @Published private(set) var elapsed: TimeInterval = 0

  private var recorder: AVAudioRecorder?
  private var meter: Timer?
  private var fileURL: URL?
  private let outbox: MessagesOutbox
  private let access: MicrophoneAccess

  /// Asks the system; injectable so tests and renders never prompt.
  struct MicrophoneAccess {
    var status: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
    var request: (@escaping @Sendable (Bool) -> Void) -> Void = { AVCaptureDevice.requestAccess(for: .audio, completionHandler: $0) }
  }

  static let meterInterval: TimeInterval = 0.05

  init(outbox: MessagesOutbox = .standard, access: MicrophoneAccess = MicrophoneAccess()) {
    self.outbox = outbox
    self.access = access
  }

  /// A fixed state, for renders.
  init(previewState: VoiceNoteState, levels: [Double], elapsed: TimeInterval) {
    outbox = .standard
    access = MicrophoneAccess()
    state = previewState
    self.levels = levels
    self.elapsed = elapsed
  }

  // MARK: Intents

  func start() {
    guard !state.isActive else { return }
    switch access.status() {
    case .authorized:
      begin()
    case .notDetermined:
      access.request { granted in
        Task { @MainActor [weak self] in granted ? self?.begin() : self?.apply(.permissionDenied) }
      }
    default:
      apply(.permissionDenied)
    }
  }

  func stop() {
    guard case .recording = state, let recorder, let fileURL else { return }
    let duration = recorder.currentTime
    recorder.stop()
    endMetering()
    self.recorder = nil
    apply(.stopped(VoiceNote(url: fileURL, duration: duration, levels: levels)))
    if case .failed = state { discardFile() }
  }

  /// The X button, or the card going away: nothing is kept.
  func cancel() {
    recorder?.stop()
    endMetering()
    recorder = nil
    if state.isBusy { return }
    discardFile()
    apply(.cancel)
    if case .failed = state { state = .idle }
    levels = []
    elapsed = 0
  }

  /// The send arrow: stops a running recording first. Returns the memo to send, or nil.
  func prepareToSend() -> VoiceNote? {
    if case .recording = state { stop() }
    guard case .recorded(let memo) = state else { return nil }
    apply(.send)
    return memo
  }

  func sendFinished(success: Bool) {
    apply(.sendFinished(success: success))
    if success {
      // The file now belongs to the sent row (and Messages); the recorder is ready for the next one.
      fileURL = nil
      state = .idle
      levels = []
      elapsed = 0
    }
  }

  /// The error line was shown; back to the plain reply bar.
  func clearFailure() { if case .failed = state { state = .idle } }

  // MARK: Recording

  private func begin() {
    for format in VoiceNoteFormat.preferred {
      guard let (recorder, url) = try? makeRecorder(format) else { continue }
      self.recorder = recorder
      fileURL = url
      levels = []
      elapsed = 0
      apply(.start(Date()))
      meter = Timer.scheduledTimer(withTimeInterval: Self.meterInterval, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.tick() }
      }
      return
    }
    apply(.recorderFailed)
  }

  /// A recorder already recording in `format`, or a throw (its file removed) so the next format is tried.
  private func makeRecorder(_ format: VoiceNoteFormat) throws -> (AVAudioRecorder, URL) {
    let url = try outbox.newFile(named: Self.fileName(), extension: format.fileExtension)
    do {
      let recorder = try AVAudioRecorder(url: url, settings: format.settings)
      recorder.isMeteringEnabled = true
      guard recorder.record(forDuration: VoiceNote.maximumDuration) else { throw VoiceNoteFailure.recorderFailed }
      return (recorder, url)
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  private func tick() {
    guard let recorder else { return }
    guard recorder.isRecording else { return stop() }  // reached the maximum length
    recorder.updateMeters()
    levels.append(VoiceLevels.normalized(power: Double(recorder.averagePower(forChannel: 0))))
    elapsed = recorder.currentTime
  }

  private func endMetering() {
    meter?.invalidate()
    meter = nil
  }

  private func discardFile() {
    if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    fileURL = nil
  }

  private func apply(_ event: VoiceNoteState.Event) { state = state.reduced(event) }

  private static func fileName() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
    return "Voice message " + formatter.string(from: Date())
  }
}

extension VoiceNoteFailure: Error {}

/// How a voice message is encoded. Messages' own audio messages are Opus in a CAF file, mono; AppleScript
/// cannot mark a file as an audio message, so the closest match is sending exactly that format. AAC in
/// .m4a is the fallback when the Opus encoder cannot start.
enum VoiceNoteFormat: CaseIterable, Equatable {
  case opusCAF, aacM4A

  /// Until the recipient side of both formats is confirmed, `defaults write <bundle id> messagesVoiceFormat m4a`
  /// records AAC first instead.
  static var preferred: [VoiceNoteFormat] { order(override: UserDefaults.standard.string(forKey: "messagesVoiceFormat")) }

  static func order(override: String?) -> [VoiceNoteFormat] {
    override?.lowercased() == "m4a" ? [.aacM4A, .opusCAF] : [.opusCAF, .aacM4A]
  }

  var fileExtension: String { self == .opusCAF ? "caf" : "m4a" }

  var settings: [String: Any] {
    switch self {
    case .opusCAF:
      return [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1]
    case .aacM4A:
      return [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      ]
    }
  }
}
