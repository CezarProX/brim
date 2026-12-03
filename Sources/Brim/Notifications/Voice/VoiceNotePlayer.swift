// VoiceNotePlayer.swift
// Brim
//
// Plays back a sent voice message from the banner's "Audio message" row.

import AVFoundation
import Foundation

@MainActor
final class VoiceNotePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
  @Published private(set) var playing: URL?
  /// 0...1 through the file that is playing.
  @Published private(set) var progress: Double = 0

  private var player: AVAudioPlayer?
  private var ticker: Timer?

  func toggle(_ url: URL) {
    if playing == url { return stop() }
    stop()
    guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
    player.delegate = self
    guard player.play() else { return }
    self.player = player
    playing = url
    progress = 0
    ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }

  func stop() {
    player?.stop()
    player = nil
    ticker?.invalidate()
    ticker = nil
    playing = nil
    progress = 0
  }

  private func tick() {
    guard let player, player.duration > 0 else { return }
    progress = min(1, player.currentTime / player.duration)
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor in self.stop() }
  }
}
