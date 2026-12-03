// NotificationReplyBar.swift
// Brim
//
// The inline reply row under a notification card (the draft lives in the model): a rounded field with
// the app's placeholder ("iMessage…", "WhatsApp…", "Telegram…") and an emoji button that opens the
// system character palette. Return sends. Sending, sent and failed states show in place.
//
// For Messages the card passes `onAttach` and `onRecord`: a "+" button before the field picks a file,
// and a waveform button inside the empty field starts a voice message. The blue send arrow then only
// appears once something is typed, as in Messages. WhatsApp and Telegram get neither: their replies
// type into a web page, which cannot carry a file.

import AppKit
import SwiftUI

struct NotificationReplyBar: View {
  let channel: ReplyChannel
  @Binding var text: String
  var replyState: NotificationHUDModel.ReplyState = .idle
  var onSend: (String) -> Void = { _ in }
  var onAttach: (() -> Void)? = nil
  var onRecord: (() -> Void)? = nil
  /// A line under the bar that takes precedence over the reply state's (a microphone error).
  var note: String? = nil
  var onFocusChange: (Bool) -> Void = { _ in }

  @FocusState private var focused: Bool

  static let sendBlue = Color(red: 0.04, green: 0.52, blue: 1)
  static let height: CGFloat = 32

  var body: some View {
    HStack(spacing: IslandSpace.s) {
      if let onAttach { attachButton(onAttach) }
      field
      if showsSendButton { sendButton.transition(.scale(scale: 0.6).combined(with: .opacity)) }
      emojiButton
    }
    .animation(.spring(duration: 0.28, bounce: 0.2), value: showsSendButton)
    .overlay(alignment: .bottomLeading) {
      if let caption {
        Text(verbatim: caption.text).font(IslandFont.caption).foregroundStyle(caption.color).lineLimit(1).offset(y: 16)
      }
    }
    .padding(.bottom, caption == nil ? 0 : 14)
  }

  private var field: some View {
    HStack(spacing: 6) {
      TextField(channel.placeholder, text: $text)
        .textFieldStyle(.plain).font(IslandFont.body).foregroundStyle(IslandInk.primary)
        .focused($focused)
        .onSubmit(send)
        .onChange(of: focused) { _, value in onFocusChange(value) }
        .disabled(replyState.isBusy)
      if let onRecord, isEmpty, !replyState.isBusy {
        Button(action: onRecord) {
          Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
            .foregroundStyle(IslandInk.secondary).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .accessibilityLabel("Record a voice message")
        .transition(.opacity)
      }
    }
    .padding(.leading, IslandSpace.m).padding(.trailing, onRecord == nil ? IslandSpace.m : 4)
    .frame(height: Self.height)
    .background(IslandFill.subtle, in: Capsule())
    .overlay(Capsule().strokeBorder(focused ? IslandFill.selected : IslandFill.hairline, lineWidth: 1))
  }

  private func attachButton(_ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(IslandInk.primary)
        .frame(width: Self.height, height: Self.height)
        .background(IslandFill.subtle, in: Circle())
    }
    .buttonStyle(IslandPressStyle())
    .disabled(replyState.isBusy)
    .accessibilityLabel("Attach a file")
  }

  private var sendButton: some View {
    Button(action: send) {
      ZStack {
        Circle().fill(canSend || replyState == .sent ? Self.sendBlue : IslandFill.selected)
        switch replyState {
        case .sending, .connecting: ProgressView().controlSize(.mini).tint(.white)
        case .sent: Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
        default:
          // Messages' paper plane once there is something to send; the classic arrow otherwise.
          Image(systemName: onRecord == nil ? "arrow.up" : "paperplane.fill").font(.system(size: 12, weight: .bold))
        }
      }
      .foregroundStyle(.white)
      .frame(width: Self.height, height: Self.height)
    }
    .buttonStyle(IslandPressStyle())
    .disabled(!canSend && replyState != .sent)
    .accessibilityLabel("Send reply")
  }

  private var emojiButton: some View {
    Button(action: openEmojiPalette) {
      Image(systemName: "face.smiling").font(.system(size: 15, weight: .medium))
        .foregroundStyle(IslandInk.secondary)
        .frame(width: Self.height, height: Self.height)
        .background(IslandFill.subtle, in: Circle())
    }
    .buttonStyle(IslandPressStyle())
    .disabled(replyState.isBusy)
    .accessibilityLabel("Insert emoji")
  }

  /// A line under the bar: the note, the error, or "Connecting…" while a linked page finishes loading.
  private var caption: (text: String, color: Color)? {
    if let note { return (note, .red) }
    switch replyState {
    case .failed(let message): return (message, .red)
    case .connecting: return (L10n.tr("Connecting…"), IslandInk.secondary)
    default: return nil
    }
  }

  private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// Without voice messages the send button always shows; with them, only once there is text (or a send runs).
  private var showsSendButton: Bool { onRecord == nil || !isEmpty || replyState.isBusy }

  private var canSend: Bool { !isEmpty && !replyState.isBusy }

  private func send() {
    guard canSend else { return }
    onSend(text)
  }

  /// The palette inserts into the first responder, so the field takes focus first.
  private func openEmojiPalette() {
    focused = true
    DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
  }
}

// MARK: - Voice message

/// Replaces the reply bar while a voice message is recorded: cancel, the live waveform with a red
/// dot, the timer and stop, then the blue send arrow.
struct VoiceRecorderBar: View {
  @ObservedObject var recorder: VoiceNoteRecorder
  var onSend: () -> Void = {}

  var body: some View {
    HStack(spacing: IslandSpace.s) {
      Button { recorder.cancel() } label: {
        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(IslandInk.primary)
          .frame(width: NotificationReplyBar.height, height: NotificationReplyBar.height)
          .background(IslandFill.subtle, in: Circle())
      }
      .buttonStyle(IslandPressStyle())
      .disabled(recorder.state.isBusy)
      .accessibilityLabel("Discard voice message")

      HStack(spacing: IslandSpace.s) {
        Circle().fill(Color.red).frame(width: 8, height: 8)
          .opacity(isRecording ? 1 : 0.35)
        VoiceWaveform(levels: shownLevels, count: 40).frame(maxWidth: .infinity)
        Text(VoiceNote.clock(shownDuration)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
          .foregroundStyle(IslandInk.primary).contentTransition(.numericText())
        if isRecording {
          Button { recorder.stop() } label: {
            Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
              .frame(width: 24, height: 24).background(IslandFill.selected, in: Circle())
          }
          .buttonStyle(IslandPressStyle())
          .accessibilityLabel("Stop recording")
        }
      }
      .padding(.leading, IslandSpace.m).padding(.trailing, 4)
      .frame(height: NotificationReplyBar.height)
      .background(IslandFill.subtle, in: Capsule())

      Button(action: onSend) {
        ZStack {
          Circle().fill(NotificationReplyBar.sendBlue)
          if recorder.state.isBusy {
            ProgressView().controlSize(.mini).tint(.white)
          } else {
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
          }
        }
        .frame(width: NotificationReplyBar.height, height: NotificationReplyBar.height)
      }
      .buttonStyle(IslandPressStyle())
      .disabled(recorder.state.isBusy)
      .accessibilityLabel("Send voice message")
    }
  }

  private var isRecording: Bool { if case .recording = recorder.state { return true } else { return false } }
  private var shownLevels: [Double] { recorder.state.memo?.levels ?? recorder.levels }
  private var shownDuration: TimeInterval { recorder.state.memo?.duration ?? recorder.elapsed }
}
