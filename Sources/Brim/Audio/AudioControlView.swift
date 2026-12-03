import AppKit
import SwiftUI

/// The Audio Control droplet, shown inside the open island: the Mac's output and microphone on the
/// left, reset-all on the right, then one volume pill per app that is making sound.
struct AudioControlView: View {
  @ObservedObject var model: AudioControlModel = .shared
  @ObservedObject var microphones: MicrophoneMuteController = .shared
  /// Off inside the island's opened-widget frame, which already shows the title.
  var showsTitle = true
  /// Set inside the island: the widget draws its own back chevron as the first control.
  var onBack: (() -> Void)?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let preferredSize = CGSize(width: 560, height: 252)
  static let rowSpacing: CGFloat = 6

  var body: some View {
    VStack(spacing: 10) {
      header
      content
    }
    .frame(maxWidth: Self.preferredSize.width)
    .frame(height: Self.preferredSize.height, alignment: .top)
    .onAppear { model.setActive(true); microphones.refresh() }
    .onDisappear { model.setActive(false) }
    .preferredColorScheme(.dark)
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 8) {
      if let onBack {
        Button(action: onBack) { AudioHeaderGlyph(symbol: "chevron.left") }
          .buttonStyle(IslandPressStyle(pressedScale: 0.86))
          .keyboardShortcut(.cancelAction)
          .help("Back to Widgets").accessibilityLabel("Back to Widgets")
      }
      outputMenu
      microphoneMenu
      if showsTitle {
        Text("Audio Control").font(IslandFont.headline).foregroundStyle(IslandInk.primary).padding(.leading, 4)
      }
      Spacer()
      Button { model.resetAll() } label: {
        AudioHeaderGlyph(symbol: "arrow.counterclockwise")
      }
      .buttonStyle(IslandPressStyle(pressedScale: 0.92))
      .disabled(!model.canResetAll).opacity(model.canResetAll ? 1 : 0.45)
      .help("Reset every app to full volume").accessibilityLabel("Reset every app to full volume")
    }
    .frame(height: AudioHeaderGlyph.size)
  }

  private var outputMenu: some View {
    Menu {
      Section("Output") {
        ForEach(model.outputs) { device in
          Button { model.setSystemOutput(device) } label: {
            Label(device.name, systemImage: model.defaultOutputUID == device.uid
              ? "checkmark" : (device.isBluetooth ? "headphones" : device.isAirPlay ? "airplayaudio" : "hifispeaker"))
          }
        }
      }
    } label: {
      AudioHeaderGlyph(symbol: "speaker.wave.3")
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help("Sound output").accessibilityLabel("Sound output")
  }

  private var microphoneMenu: some View {
    Menu {
      Button(microphones.isMuted ? L10n.tr("Unmute microphones") : L10n.tr("Mute all microphones")) { microphones.toggle() }
      if !model.inputs.isEmpty {
        Section("Microphone") {
          ForEach(model.inputs) { device in
            Button { model.setSystemInput(device) } label: {
              Label(device.name, systemImage: model.defaultInputUID == device.uid ? "checkmark" : "mic")
            }
          }
        }
      }
    } label: {
      AudioHeaderGlyph(symbol: microphones.isMuted ? "mic.slash.fill" : "mic.fill", tint: microphones.isMuted ? .red : nil)
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help(microphones.isMuted ? L10n.tr("Microphones are muted") : L10n.tr("Microphone"))
    .accessibilityLabel("Microphone")
  }

  static let note = Font.system(size: 12, weight: .medium)

  // MARK: Rows

  @ViewBuilder private var content: some View {
    if !model.isSupported {
      EmptyState(symbol: "exclamationmark.triangle", title: "Needs macOS 14.2 or newer",
                 detail: "Per-app volume uses Core Audio process taps, which older macOS versions do not have.")
    } else if model.rows.isEmpty {
      EmptyState(symbol: "speaker.zzz.fill", title: "Nothing is playing",
                 detail: "Play music or a video. The app shows up here with its own volume slider.")
    } else {
      ScrollView(.vertical, showsIndicators: false) {
        VStack(spacing: Self.rowSpacing) {
          ForEach(model.rows) { row in
            AudioVolumePill(row: row, model: model)
              .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
          }
        }
        .animation(reduceMotion ? nil : NotchMotion.layout(reduceMotion: false), value: model.rows.map(\.id))
      }
      .scrollBounceBehavior(.basedOnSize)
      .mask(alignment: .top) { listMask }
      footer
    }
  }

  static let hintHeight: CGFloat = 18

  /// Height of `count` pills stacked with their spacing.
  static func listHeight(_ count: Int) -> CGFloat {
    count <= 0 ? 0 : CGFloat(count) * AudioVolumePill.height + CGFloat(count - 1) * rowSpacing
  }

  /// Room for the pills under the header, after a footer of `footer` points.
  static func listRoom(footer: CGFloat) -> CGFloat {
    preferredSize.height - AudioHeaderGlyph.size - 10 - (footer > 0 ? footer + 10 : 0)
  }

  /// The first-drag hint shows only while nothing is adjusted and it does not push a pill out of view.
  private var showsHint: Bool {
    model.isUntouched && Self.listHeight(model.rows.count) <= Self.listRoom(footer: Self.hintHeight) + 0.5
  }

  /// Fades the bottom edge only when more apps play than fit, so a short list keeps its corners.
  private var listMask: some View {
    let footer: CGFloat = model.needsPermission ? 34 : showsHint ? Self.hintHeight : 0
    let overflows = Self.listHeight(model.rows.count) > Self.listRoom(footer: footer) + 0.5
    return VStack(spacing: 0) {
      Rectangle()
      LinearGradient(colors: [.black, .black.opacity(overflows ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 18)
    }
  }

  /// One line of setup: the permission fix when macOS refused, otherwise what the first drag does.
  @ViewBuilder private var footer: some View {
    if model.needsPermission {
      HStack(spacing: IslandSpace.s) {
        Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Color.orange)
        Text("Allow Brim under System Audio Recording").font(Self.note)
          .foregroundStyle(IslandInk.primary).lineLimit(1).minimumScaleFactor(0.85)
        Spacer(minLength: 0)
        Button("Open Settings") { Self.openAudioPrivacy() }
          .buttonStyle(IslandAppPillStyle(prominent: true, tint: .orange))
      }
      .padding(.horizontal, IslandSpace.m).frame(height: 34)
      .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: AudioVolumePill.radius, style: .continuous))
    } else if showsHint {
      Text("Drag across an app to change its volume. macOS asks once to allow System Audio Recording.")
        .font(Self.note).foregroundStyle(IslandInk.tertiary).lineLimit(1).minimumScaleFactor(0.85)
        .frame(height: Self.hintHeight)
    }
  }

  static func openAudioPrivacy() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
      NSWorkspace.shared.open(url)
    }
  }
}

/// A round header button face (output, microphone, reset).
struct AudioHeaderGlyph: View {
  static let size: CGFloat = 32
  let symbol: String
  var tint: Color?

  var body: some View {
    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
      .foregroundStyle(tint ?? Color.white.opacity(0.88))
      .frame(width: Self.size, height: Self.size)
      .background((tint ?? .white).opacity(tint == nil ? 0.13 : 0.2), in: Circle())
      .contentShape(Circle())
  }
}

private struct EmptyState: View {
  let symbol: String
  let title: String
  let detail: String

  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: symbol).font(.system(size: 26, weight: .regular)).foregroundStyle(IslandInk.tertiary)
      Text(title).font(IslandFont.headline).foregroundStyle(IslandInk.primary)
      Text(detail).font(AudioControlView.note).foregroundStyle(IslandInk.secondary)
        .multilineTextAlignment(.center).frame(maxWidth: 360)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct AppIcon: View {
  let bundleID: String
  var isSystem = false

  var body: some View {
    if isSystem {
      Image(systemName: "bell.fill").font(.system(size: 14)).foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 7).fill(LinearGradient(colors: [.gray, .gray.opacity(0.6)], startPoint: .top, endPoint: .bottom)))
    } else if let icon = Self.icon(for: bundleID) {
      Image(nsImage: icon).resizable().scaledToFit()
    } else {
      Image(systemName: "app.fill").resizable().scaledToFit().foregroundStyle(IslandInk.tertiary)
    }
  }

  /// Resolved once per app: rows re-render on every refresh, and the Launch Services lookup is not free.
  @MainActor private static var cache: [String: NSImage] = [:]

  @MainActor static func icon(for bundleID: String) -> NSImage? {
    if let cached = cache[bundleID] { return cached }
    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    if let icon { cache[bundleID] = icon }
    return icon
  }
}

extension IslandTint {
  /// Audio Control / output accent.
  static let audio = Color(red: 0.36, green: 0.78, blue: 1.0)
}
