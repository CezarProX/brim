// NotificationBannerParts.swift
// Brim
//
// Pieces of the chat banner: the round avatar with the app's badge, the unread count, the "Photo"
// chip and the picture card it opens, the "You: …" line after a reply, and the voice message row.

import AppKit
import ImageIO
import SwiftUI

/// When the banner shows an unread count: from the second unread message of a chat on, like Messages.
enum NotificationUnread {
  static func badge(_ unread: Int) -> Int? { unread >= 2 ? unread : nil }
}

/// The sender as a round avatar (initials, since Brim does not read Contacts) with the app's icon
/// in the bottom-right corner.
struct NotificationAvatar: View {
  let content: NotificationContent
  var size: CGFloat = 40

  var body: some View {
    Circle()
      .fill(LinearGradient(colors: [Color(white: 0.56), Color(white: 0.36)], startPoint: .top, endPoint: .bottom))
      .overlay(
        Text(InboxConversation.initials(for: content.title.isEmpty ? content.appName : content.title))
          .font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white))
      .frame(width: size, height: size)
      .overlay(alignment: .bottomTrailing) {
        NotificationAppIcon(content: content, size: size * 0.42)
          .padding(1.5)
          .background(Color.black, in: RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
          .offset(x: 4, y: 4)
      }
      .accessibilityHidden(true)
  }
}

/// "You: Save me a spot!" with "You" in Messages blue. A voice message just reads "Audio message":
/// its green player row below already shows it is yours.
struct SentReplyLine: View {
  let reply: SentReply

  var body: some View {
    Group {
      if case .audio = reply {
        Text(verbatim: reply.line).foregroundColor(IslandInk.secondary)
      } else {
        Text(reply.prefix).foregroundColor(NotificationReplyBar.sendBlue)
          + Text(verbatim: ": " + reply.line).foregroundColor(IslandInk.secondary)
      }
    }
    .font(IslandFont.body).lineLimit(1)
  }
}

// MARK: - Photo

/// The chip under the message that opens (and closes) its picture.
struct NotificationPhotoChip: View {
  let open: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: "photo").font(.system(size: 11, weight: .semibold))
        Text("Photo").font(.system(size: 11, weight: .semibold))
        Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold))
          .rotationEffect(.degrees(open ? 0 : 180))
      }
      .foregroundStyle(IslandInk.primary)
      .padding(.horizontal, 9).frame(height: 24)
      .background(IslandFill.raised, in: Capsule())
    }
    .buttonStyle(IslandPressStyle())
    .accessibilityLabel(open ? L10n.tr("Hide photo") : L10n.tr("Show photo"))
  }
}

/// Where the "Photo" chip goes when the picture cannot be read: the chip with a lock, why, and a
/// button to Full Disk Access. Not interactive apart from that button.
struct NotificationLockedPhotoRow: View {
  let action: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: IslandSpace.s) {
        HStack(spacing: 5) {
          Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold))
          Text(verbatim: L10n.tr("Photo")).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(IslandInk.secondary)
        .padding(.horizontal, 9).frame(height: 24)
        .background(IslandFill.raised, in: Capsule())
        .accessibilityElement(children: .combine)
        Spacer(minLength: IslandSpace.s)
        Button(action: action) {
          Text(verbatim: L10n.tr("Open Settings")).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            .foregroundStyle(IslandInk.primary)
            .padding(.horizontal, 10).frame(height: 24)
            .background(IslandFill.raised, in: Capsule())
        }
        .buttonStyle(IslandPressStyle())
      }
      Text(verbatim: L10n.tr("Allow Full Disk Access to see photos here"))
        .font(.system(size: 11)).foregroundStyle(IslandInk.secondary).lineLimit(1).minimumScaleFactor(0.85)
        .frame(height: 14, alignment: .leading)
    }
  }
}

/// The message's picture in a rounded card, with expand (opens it in Preview) and close.
struct NotificationPhotoCard: View {
  let url: URL
  var onExpand: () -> Void = {}
  var onClose: () -> Void = {}

  @State private var image: CGImage?

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Group {
        if let image {
          Image(decorative: image, scale: 2).resizable().scaledToFill()
        } else {
          Rectangle().fill(IslandFill.subtle).overlay(ProgressView().controlSize(.small))
        }
      }
      .frame(maxWidth: .infinity).frame(height: NotificationCardMetrics.photoHeight)
      .clipShape(RoundedRectangle(cornerRadius: IslandRadius.large, style: .continuous))
      HStack(spacing: 6) {
        round("arrow.up.left.and.arrow.down.right", label: "Open photo", action: onExpand)
        round("xmark", label: "Close photo", action: onClose)
      }
      .padding(10)
    }
    .task(id: url) { image = await Self.thumbnail(url) }
  }

  private func round(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        .frame(width: 26, height: 26)
        .background(.ultraThinMaterial, in: Circle())
        .background(Color.black.opacity(0.25), in: Circle())
    }
    .buttonStyle(IslandPressStyle())
    .accessibilityLabel(label)
  }

  /// A screen-sized decode off the main thread; HEIC from an iPhone works too.
  static func thumbnail(_ url: URL, maxPixels: Int = 900) async -> CGImage? {
    await Task.detached(priority: .userInitiated) {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ]
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }.value
  }
}

// MARK: - Voice

/// Vertical bars from 0...1 levels. Bars before `progress` are drawn in full white.
struct VoiceWaveform: View {
  let levels: [Double]
  var count = 44
  var progress: Double? = nil
  var tint: Color = .white

  var body: some View {
    let bars = VoiceLevels.bars(levels, count: count)
    HStack(alignment: .center, spacing: 2) {
      ForEach(bars.indices, id: \.self) { index in
        Capsule()
          .fill(tint.opacity(opacity(index, of: bars.count)))
          .frame(width: 2, height: max(2, 18 * bars[index]))
      }
    }
    .frame(height: 18)
    .accessibilityHidden(true)
  }

  private func opacity(_ index: Int, of total: Int) -> Double {
    guard let progress else { return 0.9 }
    return Double(index) / Double(max(1, total)) < progress ? 1 : 0.45
  }
}

/// A sent voice message: play, its waveform and its length, on Messages green.
struct SentAudioRow: View {
  let memo: VoiceNote
  @ObservedObject var player: VoiceNotePlayer

  static let green = Color(red: 0.13, green: 0.55, blue: 0.3)

  var body: some View {
    let playing = player.playing == memo.url
    HStack(spacing: IslandSpace.s) {
      Button { player.toggle(memo.url) } label: {
        Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 11, weight: .bold))
          .foregroundStyle(.white).frame(width: 26, height: 26)
          .contentTransition(.symbolEffect(.replace))
      }
      .buttonStyle(IslandPressStyle())
      .accessibilityLabel(playing ? L10n.tr("Pause audio message") : L10n.tr("Play audio message"))
      VoiceWaveform(levels: memo.levels, count: 52, progress: playing ? player.progress : 0)
        .frame(maxWidth: .infinity)
      Text(VoiceNote.clock(memo.duration)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
        .foregroundStyle(.white).padding(.horizontal, 8).frame(height: 22)
        .background(Self.green.opacity(0.9), in: Capsule())
    }
    .padding(.horizontal, 4).frame(height: 32)
    .background(Self.green.opacity(0.45), in: Capsule())
  }
}
