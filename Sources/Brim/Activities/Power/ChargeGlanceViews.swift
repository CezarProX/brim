import SwiftUI

/// The charging HUD's card: the battery menu's state and time to full with the adapter's watts, the
/// level, and on a weak adapter one gentle amber line. Live: it follows the Mac while it is open.
struct ChargeGlanceHUDBody: View {
  let flash: IslandFlash
  /// The reading when the flash appeared; it decides whether the hint row exists, so the card's
  /// size never changes under the pointer.
  let snapshot: ChargeReading
  let barWidth: CGFloat
  let spacing: CGFloat
  @ObservedObject private var model = ChargeStatusModel.shared

  init(flash: IslandFlash, snapshot: ChargeReading, barWidth: CGFloat, spacing: CGFloat) {
    self.flash = flash
    self.snapshot = snapshot
    self.barWidth = barWidth
    self.spacing = spacing
  }

  private var reading: ChargeReading {
    // Unplugged while the card is open: keep the last plugged-in words rather than flip to "On battery".
    guard let live = model.reading, live.externalPower else { return snapshot }
    return live
  }

  var body: some View {
    let reading = reading
    VStack(spacing: spacing) {
      HStack(spacing: 10) {
        HUDSymbolView(symbol: symbol(reading), tint: flash.tint, size: 18, id: flash.id)
        VStack(alignment: .leading, spacing: 1) {
          Text(ChargeGlance.title(reading)).font(IslandFont.headline).foregroundStyle(IslandInk.primary)
            .lineLimit(1)
          Text(ChargeGlance.detail(reading)).font(.system(size: 12)).foregroundStyle(IslandInk.secondary)
            .monospacedDigit().lineLimit(1).contentTransition(.numericText(countsDown: true))
        }
        Spacer(minLength: 8)
        Text("\(reading.percent)%")
          .font(IslandFont.headline).monospacedDigit().foregroundStyle(IslandInk.primary)
          .contentTransition(.numericText())
      }
      .frame(height: 34)
      HUDLevelBar(value: Double(reading.percent) / 100, tint: flash.tint, width: barWidth, height: 7)
      if HUDMetrics.showsChargeHint(flash), let watts = snapshot.adapterWatts {
        Text(ChargeGlance.slowHint(watts: watts))
          .font(.system(size: 11, weight: .medium)).foregroundStyle(ChargeGlanceStyle.slow)
          .lineLimit(1).minimumScaleFactor(0.85)
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: 14)
      }
    }
    .animation(.spring(duration: 0.3, bounce: 0), value: reading)
    .onAppear { model.start() }
  }

  private func symbol(_ reading: ChargeReading) -> String {
    switch ChargeState(reading) {
    case .charging: "bolt.fill"
    case .onHold: "pause.circle.fill"
    case .full: "battery.100percent.bolt"
    case .onBattery: flash.symbol
    }
  }
}

/// One quiet line under the Mac in the battery widget while it is plugged in: the adapter's watts,
/// or the amber slow-charger hint. Nothing on battery or when macOS does not report the adapter.
struct ChargeAdapterLine: View {
  @ObservedObject var model: ChargeStatusModel = .shared

  var body: some View {
    Group {
      if let reading = model.reading, reading.externalPower, let watts = reading.adapterWatts {
        if model.isSlow {
          Text(ChargeGlance.slowHint(watts: watts)).foregroundStyle(ChargeGlanceStyle.slow)
        } else if let text = ChargeGlance.wattsText(watts) {
          Text(L10n.tr("%@ adapter", text)).foregroundStyle(IslandInk.tertiary)
        }
      }
    }
    .font(IslandFont.caption).lineLimit(1).minimumScaleFactor(0.85)
    .onAppear { model.start() }
  }
}

enum ChargeGlanceStyle {
  /// Amber, softer than a warning: the Mac is fine, just charging slowly.
  static let slow = Color(red: 1, green: 0.74, blue: 0.27)
}
