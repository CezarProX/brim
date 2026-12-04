// NotificationCardView.swift
// Brim
//
// The island's notification surfaces. `NotificationCompactView` sits on the wings (app icon on
// the left, sender on the right); `NotificationCardView` is the expanded card with body, time,
// dismiss, "+N" queue badge and, for Messages, WhatsApp and Telegram, an inline reply bar.

import AppKit
import SwiftUI

/// Icon for a notification: the app's real icon, or a tinted initial when the app is unknown.
struct NotificationAppIcon: View {
  let content: NotificationContent
  var size: CGFloat = 40

  var body: some View {
    Group {
      if let image = NotificationAppResolver.shared.icon(forBundleID: content.bundleID) {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
      } else {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
          .fill(fallbackColor.gradient)
          .overlay(Text(String(content.appName.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .bold, design: .rounded)).foregroundStyle(.white))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private var fallbackColor: Color {
    let hue = Double(abs(content.appName.hashValue % 360)) / 360
    return Color(hue: hue, saturation: 0.55, brightness: 0.85)
  }
}

// MARK: - Compact

/// The closed island's notification: on a notch the app icon is centred in the left wing and the
/// sender in the right one (nothing under the camera); on the pill (`notchWidth == 0`) icon and
/// sender form one centred group. Laid out by `CompactLayout`, like every other compact row.
struct NotificationCompactView: View {
  let content: NotificationContent
  var overflow = 0
  /// Width of the camera housing between the two wings; 0 on the pill.
  var notchWidth: CGFloat = 0
  /// Each wing's width beside the housing (notch only).
  var wing: CGFloat = 0
  /// How far the notch shape's side edges sit inside the wings' frame.
  var shoulder: CGFloat = 0

  private static let badgeGap: CGFloat = 6

  static func sender(_ content: NotificationContent) -> String {
    content.title.isEmpty ? content.appName : content.title
  }

  /// Width of the sender plus the "+N" badge; the island is sized from it.
  static func labelWidth(_ content: NotificationContent, overflow: Int, floating: Bool) -> CGFloat {
    let limit = floating ? CompactLayout.pillLabelLimit : CompactLayout.notchLabelLimit
    return CompactLayout.labelWidth(sender(content), limit: limit)
      + (overflow > 0 ? badgeGap + badgeWidth(overflow) : 0)
  }

  /// An upper bound for the badge: its caption text measured at label size, plus its padding.
  static func badgeWidth(_ count: Int) -> CGFloat { 12 + CompactLayout.labelWidth("+\(count)", limit: 40) }

  var body: some View {
    Group {
      if notchWidth > 0 {
        CompactWingsRow(leftWing: wing, rightWing: wing, notchWidth: notchWidth, shoulder: shoulder) {
          icon
        } trailing: {
          label
        }
      } else {
        CompactGroupRow { icon } trailing: { label }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(content.appName) notification from \(content.title)")
  }

  private var icon: some View { NotificationAppIcon(content: content, size: 22) }

  private var label: some View {
    HStack(spacing: Self.badgeGap) {
      Text(Self.sender(content))
        .font(CompactLayout.labelFont).foregroundStyle(IslandInk.primary)
        .lineLimit(1).truncationMode(.tail).minimumScaleFactor(CompactLayout.labelMinimumScale)
      if overflow > 0 { NotificationOverflowBadge(count: overflow).fixedSize() }
    }
    .frame(width: Self.labelWidth(content, overflow: overflow, floating: notchWidth == 0))
  }
}

struct NotificationOverflowBadge: View {
  let count: Int
  var body: some View {
    Text("+\(count)")
      .font(IslandFont.caption.monospacedDigit()).foregroundStyle(IslandInk.primary)
      .padding(.horizontal, 6).frame(height: 18)
      .background(IslandFill.selected, in: Capsule())
      .contentTransition(.numericText())
  }
}

// MARK: - Expanded card

/// What the chat banner's own controls ask the model for.
struct NotificationBannerActions {
  var togglePhoto: () -> Void = {}
  var expandPhoto: () -> Void = {}
  var attach: () -> Void = {}
  var sendVoice: () -> Void = {}
  /// Opens Full Disk Access in System Settings from the locked photo row.
  var allowPhotos: () -> Void = {}
}

struct NotificationCardView: View {
  let content: NotificationContent
  var overflow = 0
  var replyState: NotificationHUDModel.ReplyState = .idle
  var now = Date()
  var onOpen: () -> Void = {}
  var onDismiss: () -> Void = {}
  var onReply: (String) -> Void = { _ in }
  var onHoldChange: (Bool) -> Void = { _ in }
  /// The reply field's text, kept by the model so it survives the link panel.
  var draft: Binding<String> = .constant("")
  /// Non-nil while the inline "Link WhatsApp to reply" panel replaces the reply bar.
  var linkPhase: LinkPhase?
  var link = NotificationLinkActions()
  /// Unread messages in this chat; the red count shows from two on.
  var unread = 0
  /// The message's picture, found in Messages' database (only with Full Disk Access).
  var attachment: URL?
  var photoOpen = false
  /// The message looks like a picture but Full Disk Access is missing: the chip shows locked.
  var photoLocked = false
  /// Set once a reply went out: the banner then reads "You: …" (or shows the voice message).
  var sent: SentReply?
  /// Voice messages and playback; nil hides the voice and attach controls.
  var voice: VoiceNoteRecorder?
  var player: VoiceNotePlayer?
  var banner = NotificationBannerActions()

  @State private var hovered = false
  @State private var dragY: CGFloat = 0
  @State private var replyFocused = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: IslandSpace.m) {
      HStack(alignment: .top, spacing: IslandSpace.m) {
        if isChat { NotificationAvatar(content: content, size: 40) } else { NotificationAppIcon(content: content, size: 40) }
        textColumn
        trailing
      }
      if showsPhoto {
        NotificationPhotoChip(open: photoOpen, action: banner.togglePhoto)
          .transition(.islandContent)
      } else if showsLockedPhoto {
        NotificationLockedPhotoRow(action: banner.allowPhotos).transition(.islandContent)
      }
      replyArea
      if showsPhoto, photoOpen, let attachment {
        NotificationPhotoCard(url: attachment, onExpand: banner.expandPhoto, onClose: banner.togglePhoto)
          .transition(.islandContent)
      }
    }
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: linkPhase == nil)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: photoOpen)
    .animation(NotchMotion.layout(reduceMotion: reduceMotion), value: sent)
    .padding(IslandSpace.m)
    .frame(width: NotificationCardMetrics.width, alignment: .leading)
    .contentShape(Rectangle())
    .offset(y: min(0, dragY))
    .opacity(1 - min(0.6, Double(-min(0, dragY)) / 80))
    .onHover { inside in
      hovered = inside
      onHoldChange(inside || replyFocused)
    }
    .onTapGesture(perform: onOpen)
    // The reply bar goes away once a reply is sent, taking the field's focus with it.
    .onChange(of: sent) { _, value in
      guard value != nil, replyFocused else { return }
      replyFocused = false
      onHoldChange(hovered)
    }
    .gesture(swipeUp, including: linkPhase == nil ? .all : .subviews)
    .animation(NotchMotion.feedback(reduceMotion: reduceMotion), value: hovered)
    .accessibilityElement(children: .contain)
    .accessibilityAction(named: "Dismiss", onDismiss)
  }

  /// Messages, WhatsApp and Telegram read as a conversation: avatar, sender, message.
  private var isChat: Bool { content.supportsReply }
  private var showsPhoto: Bool { attachment != nil && sent == nil }
  private var showsLockedPhoto: Bool { photoLocked && sent == nil }

  @ViewBuilder
  private var replyArea: some View {
    if case .audio(let memo) = sent, let player {
      SentAudioRow(memo: memo, player: player).transition(.islandContent)
    } else if sent == nil, content.supportsReply, let channel = content.replyChannel {
      if let linkPhase {
        ReplyLinkPanel(
          channel: channel, phase: linkPhase, hasDraft: !draft.wrappedValue.isEmpty, onClose: link.cancel,
          onRetry: link.retry, onOpenPage: link.openPage)
        .contentShape(Rectangle())
        .onTapGesture {}
        .transition(.islandContent)
      } else if channel == .messages, let voice {
        MessagesComposer(
          voice: voice, text: draft, replyState: replyState, onSend: onReply, onAttach: banner.attach,
          onSendVoice: banner.sendVoice, onFocusChange: focusChanged)
        .transition(.islandContent)
      } else {
        NotificationReplyBar(channel: channel, text: draft, replyState: replyState, onSend: onReply,
                             onFocusChange: focusChanged)
          .transition(.islandContent)
      }
    }
  }

  private func focusChanged(_ focused: Bool) {
    replyFocused = focused
    if focused { link.fieldFocused() }
    onHoldChange(focused || hovered)
  }

  private var textColumn: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !isChat {
        Text(content.appName.uppercased())
          .font(IslandFont.caption).tracking(0.6).foregroundStyle(IslandInk.tertiary).lineLimit(1)
      }
      if !content.title.isEmpty {
        Text(content.title).font(IslandFont.headline).foregroundStyle(IslandInk.primary).lineLimit(1)
      }
      if !content.subtitle.isEmpty {
        Text(content.subtitle).font(IslandFont.label).foregroundStyle(IslandInk.secondary).lineLimit(1)
      }
      if let sent {
        SentReplyLine(reply: sent).transition(.opacity)
      } else if !content.body.isEmpty {
        Text(content.body).font(IslandFont.body).foregroundStyle(IslandInk.secondary)
          .lineLimit(2).fixedSize(horizontal: false, vertical: true)
          .contentTransition(.opacity)
      }
    }
    .padding(.top, isChat ? 3 : 0)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var trailing: some View {
    VStack(alignment: .trailing, spacing: IslandSpace.s) {
      HStack(spacing: 6) {
        if let count = NotificationUnread.badge(unread) {
          InboxUnreadBadge(count: count).transition(.scale.combined(with: .opacity))
        }
        ZStack(alignment: .topTrailing) {
          Text(NotificationTimeLabel.text(for: content.date, now: now))
            .font(IslandFont.caption).foregroundStyle(IslandInk.tertiary).opacity(hovered ? 0 : 1)
          Button(action: onDismiss) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(IslandInk.primary)
              .frame(width: 20, height: 20).background(IslandFill.raised, in: Circle())
          }
          .buttonStyle(IslandPressStyle())
          .opacity(hovered ? 1 : 0)
          .accessibilityLabel("Dismiss notification")
        }
      }
      .padding(.top, isChat ? 3 : 0)
      if overflow > 0 { NotificationOverflowBadge(count: overflow) }
    }
  }

  private var swipeUp: some Gesture {
    DragGesture(minimumDistance: 6)
      .onChanged { dragY = $0.translation.height }
      .onEnded { value in
        if value.translation.height < -28 || value.predictedEndTranslation.height < -70 { onDismiss() }
        withAnimation(NotchMotion.layout(reduceMotion: reduceMotion)) { dragY = 0 }
      }
  }
}

/// The Messages reply row: the reply bar with "+" and the voice button, or the recorder while a
/// voice message is being made.
struct MessagesComposer: View {
  @ObservedObject var voice: VoiceNoteRecorder
  @Binding var text: String
  var replyState: NotificationHUDModel.ReplyState
  var onSend: (String) -> Void
  var onAttach: () -> Void
  var onSendVoice: () -> Void
  var onFocusChange: (Bool) -> Void

  var body: some View {
    if voice.state.isActive {
      VoiceRecorderBar(recorder: voice, onSend: onSendVoice)
        .overlay(alignment: .bottomLeading) {
          // A voice message that did not go out stays recorded; say why under the bar.
          if let message = sendFailure {
            Text(verbatim: message).font(IslandFont.caption).foregroundStyle(.red).lineLimit(1).offset(y: 16)
          }
        }
        .padding(.bottom, sendFailure == nil ? 0 : NotificationCardMetrics.captionLine)
        .transition(.opacity)
    } else {
      NotificationReplyBar(
        channel: .messages, text: $text, replyState: replyState, onSend: onSend, onAttach: onAttach,
        onRecord: { voice.start() }, note: failure, onFocusChange: onFocusChange)
    }
  }

  private var failure: String? {
    if case .failed(let reason) = voice.state { return reason.message }
    return nil
  }

  private var sendFailure: String? {
    if case .failed(let message) = replyState { return message }
    return nil
  }
}

/// What the link panel inside a card can ask for.
struct NotificationLinkActions {
  var cancel: () -> Void = {}
  var retry: () -> Void = {}
  var openPage: () -> Void = {}
  var fieldFocused: () -> Void = {}
}

/// Heights of the open card below the notch.
enum NotificationCardMetrics {
  static let width: CGFloat = 372
  static let plain: CGFloat = 92
  static let withReply: CGFloat = 136
  /// The link panel takes the reply bar's place (32 pt) and its own height.
  static let linking: CGFloat = withReply - 32 + ReplyLinkPanel.height
  /// The "Photo" chip (24 pt) and the gap above it.
  static let chipRow: CGFloat = 24 + IslandSpace.m
  /// The locked row (chip 24 pt, 6 pt, one caption line) and the gap above it.
  static let lockedRow: CGFloat = 24 + 6 + 14 + IslandSpace.m
  /// The picture card and the gap above it.
  static let photoHeight: CGFloat = 200
  static let photoCard: CGFloat = photoHeight + IslandSpace.m

  /// What the card currently shows, for its height.
  struct Layout: Equatable {
    var replyBar = false
    var linking = false
    var attachmentChip = false
    var lockedPhoto = false
    var photoOpen = false
    var sent: SentReply? = nil
    /// A line under the reply bar or the recorder: an error, a microphone note or "Connecting…".
    var replyCaption = false
  }

  /// The caption line under the reply bar (NotificationReplyBar pads itself by this much).
  static let captionLine: CGFloat = 14

  static func height(_ layout: Layout) -> CGFloat {
    var height = plain
    if let sent = layout.sent {
      // A sent text leaves the banner alone; a voice message shows its player where the bar was.
      if case .audio = sent { height = withReply }
    } else if layout.replyBar {
      height = layout.linking ? linking : withReply
      if layout.replyCaption, !layout.linking { height += captionLine }
    }
    if layout.attachmentChip, layout.sent == nil {
      height += chipRow
      if layout.photoOpen { height += photoCard }
    } else if layout.lockedPhoto, layout.sent == nil {
      height += lockedRow
    }
    return height
  }

  static func bodyHeight(supportsReply: Bool, linking isLinking: Bool) -> CGFloat {
    height(Layout(replyBar: supportsReply, linking: isLinking))
  }
}

// MARK: - Host bound to the shared model

/// What the shell embeds: the expanded card for the current notification, if any.
struct NotificationHUDHost: View {
  @ObservedObject var model: NotificationHUDModel = .shared

  var body: some View {
    if let item = model.current {
      Group {
        if let linker = model.replies.linker, model.replies.linkingItemID == item.id {
          LinkerPhaseReader(linker: linker) { card(item, phase: $0, linker: linker) }
        } else {
          card(item, phase: nil, linker: nil)
        }
      }
      .id(item.id)
      .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
    }
  }

  private func card(_ item: NotificationContent, phase: LinkPhase?, linker: ReplyLinker?) -> NotificationCardView {
    let replies = model.replies
    let draft = Binding(get: { replies.drafts[item.id] ?? "" }, set: { replies.drafts[item.id] = $0 })
    let actions = NotificationLinkActions(
      cancel: { replies.cancelLink() }, retry: { linker?.retry() },
      openPage: {
        if let session = linker?.session as? WebMessengerSession { WebMessengerConnectWindow.show(for: session) }
      },
      fieldFocused: { model.replyFieldFocused(item) })
    let banner = NotificationBannerActions(
      togglePhoto: { model.togglePhoto(item) }, expandPhoto: { model.openAttachment(item) },
      attach: { model.attachFile(to: item) }, sendVoice: { model.sendVoice(to: item) },
      allowPhotos: { model.openFullDiskAccessSettings() })
    return NotificationCardView(
      content: item, overflow: model.overflow, replyState: model.replyState,
      onOpen: { model.open(item) }, onDismiss: { model.dismiss() },
      onReply: { model.reply($0, to: item) }, onHoldChange: { model.setPaused($0) },
      draft: draft, linkPhase: phase, link: actions,
      unread: model.inbox.unread(for: item), attachment: model.attachments[item.id],
      photoOpen: model.photoOpen == item.id, photoLocked: model.lockedPhotos.contains(item.id), sent: model.sent[item.id],
      voice: AppSettings.shared.messagesFileSendingEnabled ? model.voice : nil, player: model.player, banner: banner)
  }
}

/// Re-renders its content whenever the linker's phase changes.
private struct LinkerPhaseReader<Content: View>: View {
  @ObservedObject var linker: ReplyLinker
  let content: (LinkPhase) -> Content

  var body: some View { content(linker.phase) }
}
