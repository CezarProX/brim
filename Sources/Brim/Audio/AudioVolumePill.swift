import SwiftUI

/// Where a pill's fill ends for a value, and which value a pointer position means. The whole pill
/// is the slider: its full width is `maximum` (100%, or 200% with boost on).
enum AudioPillMath {
  /// Pointer this close to 100% (as a slider value) snaps to it, so boost is never entered by accident.
  static let detent = 0.04

  static func fraction(_ value: Double, maximum: Double) -> Double {
    guard value.isFinite, maximum > 0 else { return 0 }
    return min(max(value / maximum, 0), 1)
  }

  static func value(atX x: CGFloat, width: CGFloat, maximum: Double) -> Double {
    guard width > 0, x.isFinite, maximum > 0 else { return 0 }
    var next = Double(x) / Double(width) * maximum
    if maximum > 1, abs(next - 1) < detent { next = 1 }
    return min(max(next, 0), maximum)
  }

  /// Where 100% sits along the pill, drawn as a hairline when boost makes the pill longer.
  static func unityMark(maximum: Double) -> Double? { maximum > 1 ? 1 / maximum : nil }

  /// One arrow-key or VoiceOver step (5%), kept on whole percents.
  static func step(_ value: Double, up: Bool, maximum: Double) -> Double {
    let next = ((value + (up ? 0.05 : -0.05)) * 100).rounded() / 100
    return min(max(next, 0), maximum)
  }
}

/// One app in Audio Control: a full-width rounded pill whose filled part is the volume. Drag
/// anywhere on it to set the level; right-click for mute, the app's own output and reset.
struct AudioVolumePill: View {
  let row: AudioAppRow
  @ObservedObject var model: AudioControlModel
  @State private var hovering = false
  @State private var dragging = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let height: CGFloat = 46
  /// A full capsule: the fill is clipped by the same rounded ends.
  static let radius: CGFloat = height / 2

  private var value: Double { row.muted ? 0 : row.slider }

  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      let maximum = model.maxSlider
      let fill = width * AudioPillMath.fraction(value, maximum: maximum)
      ZStack(alignment: .leading) {
        Rectangle().fill(Color.white.opacity(hovering || dragging ? 0.09 : 0.065))
        Rectangle().fill(Color.white.opacity(dragging ? 0.3 : hovering ? 0.26 : 0.22)).frame(width: fill)
        if let mark = AudioPillMath.unityMark(maximum: maximum) {
          if value > 1.0005 {
            // The boosted part, past 100%, is tinted so it reads as louder than the app itself.
            Rectangle().fill(Color.orange.opacity(0.3)).frame(width: max(0, fill - width * mark)).offset(x: width * mark)
          }
          Rectangle().fill(Color.white.opacity(0.32)).frame(width: 1).offset(x: width * mark - 0.5)
        }
        label
      }
      .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
      .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { drag in
            dragging = true
            model.setSlider(row.id, AudioPillMath.value(atX: drag.location.x, width: width, maximum: maximum))
          }
          .onEnded { _ in dragging = false })
      .animation(reduceMotion || dragging ? nil : NotchMotion.feedback(reduceMotion: false), value: fill)
    }
    .frame(height: Self.height)
    .onHover { hovering = $0 }
    .animation(NotchMotion.feedback(reduceMotion: reduceMotion), value: hovering)
    .contextMenu { menu }
    .accessibilityElement()
    .accessibilityLabel(row.entry.name)
    .accessibilityValue(row.muted ? L10n.tr("Muted") : AudioGainMath.percentLabel(row.slider))
    .accessibilityAdjustableAction { direction in
      model.setSlider(row.id, AudioPillMath.step(value, up: direction == .increment, maximum: model.maxSlider))
    }
  }

  private var label: some View {
    HStack(spacing: 10) {
      AppIcon(bundleID: row.id, isSystem: row.entry.isSystemSounds)
        .frame(width: 22, height: 22).opacity(row.entry.isPlaying ? 1 : 0.55)
      Text(row.entry.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(IslandInk.primary).lineLimit(1)
      if let device = routedDevice {
        Label(device, systemImage: "airplayaudio").labelStyle(.titleAndIcon)
          .font(.system(size: 11.5, weight: .medium)).foregroundStyle(IslandTint.audio).lineLimit(1)
      }
      Spacer(minLength: 6)
      if row.needsPermission || row.error != nil {
        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Color.orange)
          .help(row.needsPermission ? L10n.tr("Needs permission") : row.error ?? "")
      }
      if row.muted {
        Label("Muted", systemImage: "speaker.slash.fill").labelStyle(.titleAndIcon)
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6))
      } else {
        Text(AudioGainMath.percentLabel(row.slider)).font(.system(size: 13.5, weight: .semibold).monospacedDigit())
          .foregroundStyle(row.slider > 1.0005 ? Color.orange : Color.white.opacity(0.82))
          .contentTransition(.numericText())
      }
    }
    .padding(.leading, 16).padding(.trailing, 20)
    .allowsHitTesting(false)
  }

  private var routedDevice: String? {
    guard let uid = row.outputUID else { return nil }
    return model.outputs.first { $0.uid == uid }?.name
  }

  @ViewBuilder private var menu: some View {
    Button(row.muted ? L10n.tr("Unmute") : L10n.tr("Mute")) { model.toggleMute(row.id) }
    Menu("Output for this app") {
      Button { model.setOutput(row.id, uid: nil) } label: {
        Label("System default", systemImage: row.outputUID == nil ? "checkmark" : "speaker.wave.2")
      }
      Divider()
      ForEach(model.outputs) { device in
        Button { model.setOutput(row.id, uid: device.uid) } label: {
          Label(device.name, systemImage: row.outputUID == device.uid ? "checkmark" : (device.isBluetooth ? "headphones" : "hifispeaker"))
        }
      }
    }
    if !row.isNeutral {
      Divider()
      Button("Reset") { model.reset(row.id) }
    }
  }
}
