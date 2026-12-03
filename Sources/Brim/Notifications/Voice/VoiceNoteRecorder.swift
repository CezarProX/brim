// VoiceNoteRecorder.swift
// Brim
//
// Records the reply bar's voice message: asks for the microphone the first time, records AAC into
// the Messages outbox, and meters the input 20 times a second for the live waveform. The flow itself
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
    do {
      let url = try outbox.newFile(named: Self.fileName(), extension: "m4a")
      let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      ]
      let recorder = try AVAudioRecorder(url: url, settings: settings)
      recorder.isMeteringEnabled = true
      guard recorder.record(forDuration: VoiceNote.maximumDuration) else { throw VoiceNoteFailure.recorderFailed }
      self.recorder = recorder
      fileURL = url
      levels = []
      elapsed = 0
      apply(.start(Date()))
      meter = Timer.scheduledTimer(withTimeInterval: Self.meterInterval, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.tick() }
      }
    } catch {
      discardFile()
      apply(.recorderFailed)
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
