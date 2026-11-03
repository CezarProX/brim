import AppKit
import SwiftUI
import Testing

@testable import Brim

/// The charging HUD card: its footprint, and a render to `.renders/charge-glance.png`.
@MainActor
@Suite(.serialized)
struct ChargeGlanceCardTests {
  private func flash(_ charge: ChargeReading) -> IslandFlash {
    IslandFlash(
      title: "Charging", symbol: "bolt.fill", tint: .green, value: Double(charge.percent) / 100, until: .distantFuture,
      charge: charge)
  }

  @Test func onlyAWeakAdapterAddsTheHintRow() {
    let notch = HUDMetrics(notchWidth: 190, closedHeight: 32)
    let pill = HUDMetrics(notchWidth: 190, closedHeight: 32, floating: true)
    let mac = ChargeStatusModel.currentMacClass
    let weak = ChargeReading(percent: 40, externalPower: true, isCharging: true, adapterWatts: mac.slowBelowWatts - 1)
    let strong = ChargeReading(percent: 40, externalPower: true, isCharging: true, adapterWatts: 140)
    #expect(
      notch.cardSize(for: flash(weak)).height == notch.cardSize(for: flash(strong)).height + HUDMetrics.chargeHintHeight)
    #expect(pill.cardSize(for: flash(weak)).height > pill.cardSize(for: flash(strong)).height)
    let plain = IslandFlash(title: "Charging", symbol: "bolt.fill", tint: .green, value: 0.4, until: .distantFuture)
    #expect(notch.cardSize(for: flash(strong)) == notch.cardSize(for: plain), "Same footprint as today's battery card")
  }

  @Test func rendersTheCards() throws {
    let model = ChargeStatusModel.shared
    // Unplugged, so every card shows its own snapshot rather than this Mac's live charge.
    model.preview(ChargeReading(percent: 0, externalPower: false, isCharging: false))
    defer { model.preview(nil) }
    let slowWatts = ChargeStatusModel.currentMacClass.slowBelowWatts / 2
    let cases = [
      ChargeReading(percent: 46, externalPower: true, isCharging: true, minutesToFull: 80, adapterWatts: 96),
      ChargeReading(percent: 46, externalPower: true, isCharging: true, adapterWatts: 65),
      ChargeReading(percent: 46, externalPower: true, isCharging: true, minutesToFull: 190, adapterWatts: slowWatts),
      ChargeReading(percent: 80, externalPower: true, isCharging: false, adapterWatts: 65),
    ]
    let notch = HUDMetrics(notchWidth: 190, closedHeight: 32)
    let pill = HUDMetrics(notchWidth: 190, closedHeight: 37, floating: true)
    let rows = VStack(alignment: .leading, spacing: 12) {
      ForEach(Array(cases.enumerated()), id: \.offset) { _, reading in
        HStack(alignment: .top, spacing: 14) {
          card(flash(reading), metrics: notch)
          card(flash(reading), metrics: pill)
        }
      }
    }
    .padding(14).background(Color(white: 0.12)).environment(\.colorScheme, .dark)
    let renderer = ImageRenderer(content: rows)
    renderer.scale = 2
    let image = try #require(renderer.nsImage)
    let tiff = try #require(image.tiffRepresentation)
    let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".renders")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent("charge-glance.png"))
  }

  private func card(_ flash: IslandFlash, metrics: HUDMetrics) -> some View {
    let size = metrics.cardSize(for: flash)
    return HUDCardView(flash: flash, metrics: metrics)
      .background(
        UnevenRoundedRectangle(
          topLeadingRadius: metrics.floating ? 28 : 0, bottomLeadingRadius: 28, bottomTrailingRadius: 28,
          topTrailingRadius: metrics.floating ? 28 : 0
        ).fill(.black))
      .frame(width: size.width, height: size.height)
  }
}

struct ChargeGlanceTests {
  /// English, independent of the shared L10n bundle other suites switch while running.
  private let en: Localize = { $0 }

  private func reading(
    _ percent: Int, power: Bool = true, charging: Bool = true, charged: Bool = false, toFull: Int? = nil,
    watts: Int? = nil
  ) -> ChargeReading {
    ChargeReading(
      percent: percent, externalPower: power, isCharging: charging, isCharged: charged, minutesToFull: toFull,
      adapterWatts: watts)
  }

  @Test func thirtyWattsIsSlowOnAFourteenInchProButNinetySixIsNot() {
    let pro14 = MacPowerClass.identify(model: "Mac16,8", performanceCores: 10)
    #expect(pro14 == .pro14)
    #expect(ChargeGlance.isSlow(watts: 30, mac: pro14))
    #expect(!ChargeGlance.isSlow(watts: 96, mac: pro14))
    #expect(!ChargeGlance.isSlow(watts: 65, mac: pro14))
    #expect(!ChargeGlance.isSlow(watts: 70, mac: pro14))
  }

  @Test func sixteenInchProWantsMoreThanSixtySevenWatts() {
    let pro16 = MacPowerClass.identify(model: "Mac16,7", performanceCores: 10)
    #expect(pro16 == .pro16)
    #expect(ChargeGlance.isSlow(watts: 67, mac: pro16))
    #expect(!ChargeGlance.isSlow(watts: 96, mac: pro16))
    #expect(!ChargeGlance.isSlow(watts: 140, mac: pro16))
  }

  @Test func airIsFineOnThirtyWattsAndSlowOnAPhoneCharger() {
    let air = MacPowerClass.identify(model: "Mac16,12", performanceCores: 4)
    #expect(air == .light)
    #expect(!ChargeGlance.isSlow(watts: 30, mac: air))
    #expect(ChargeGlance.isSlow(watts: 20, mac: air))
  }

  @Test func unknownModelsFallBackOnTheChipAndNeverWarnWithoutAReason() {
    #expect(MacPowerClass.identify(model: "Mac99,1", performanceCores: 8) == .pro14)
    #expect(MacPowerClass.identify(model: "Mac99,2", performanceCores: 4) == .light)
    #expect(MacPowerClass.identify(model: "MacBookAir99,1", performanceCores: 8) == .light)
    #expect(MacPowerClass.identify(model: "", performanceCores: nil) == .light)
  }

  @Test func slowHintOnlyWhileTheBatteryStillNeedsCharge() {
    #expect(ChargeGlance.isSlow(reading(40, watts: 30), mac: .pro14))
    #expect(ChargeGlance.isSlow(reading(60, charging: false, watts: 30), mac: .pro14), "On hold below 100% still counts")
    #expect(!ChargeGlance.isSlow(reading(100, charging: false, charged: true, watts: 30), mac: .pro14))
    #expect(!ChargeGlance.isSlow(reading(40, power: false, charging: false, watts: 30), mac: .pro14))
    #expect(!ChargeGlance.isSlow(reading(40), mac: .pro14), "Unknown wattage never warns")
  }

  @Test func statesFollowTheBatteryMenu() {
    #expect(ChargeState(reading(40)) == .charging)
    #expect(ChargeState(reading(80, charging: false)) == .onHold)
    #expect(ChargeState(reading(100, charging: false)) == .full)
    #expect(ChargeState(reading(97, charging: false, charged: true)) == .full)
    #expect(ChargeState(reading(55, power: false, charging: false)) == .onBattery)
  }

  @Test func timeToFullReadsLikeTheBatteryMenu() {
    #expect(ChargeGlance.timeText(minutes: 80, localize: en) == "1 hr 20 min until full")
    #expect(ChargeGlance.timeText(minutes: 60, localize: en) == "1 hr until full")
    #expect(ChargeGlance.timeText(minutes: 12, localize: en) == "12 min until full")
    #expect(ChargeGlance.timeText(minutes: nil, localize: en) == "Calculating…")
    #expect(ChargeGlance.timeText(minutes: 0, localize: en) == "Calculating…")
  }

  @Test func detailJoinsTimeAndWattage() {
    #expect(ChargeGlance.detail(reading(40, toFull: 80, watts: 96), localize: en) == "1 hr 20 min until full · 96 W")
    #expect(ChargeGlance.detail(reading(40, watts: 96), localize: en) == "Calculating… · 96 W")
    #expect(ChargeGlance.detail(reading(40, toFull: 25), localize: en) == "25 min until full")
    #expect(ChargeGlance.detail(reading(80, charging: false, watts: 65), localize: en) == "Plugged in · 65 W")
    #expect(ChargeGlance.detail(reading(55, power: false, charging: false, watts: 65), localize: en) == "")
    #expect(ChargeGlance.title(reading(80, charging: false), localize: en) == "Charging on hold")
    #expect(ChargeGlance.title(reading(100, charging: false), localize: en) == "Fully charged")
  }

  @Test func slowHintNamesTheWattage() {
    #expect(ChargeGlance.slowHint(watts: 30, localize: en) == "Charging slowly · 30 W is low for this Mac")
  }

  @Test func shortDurations() {
    #expect(ShortDuration.text(seconds: 41, localize: en) == "41 s")
    #expect(ShortDuration.text(seconds: 59.9, localize: en) == "59 s")
    #expect(ShortDuration.text(seconds: 180, localize: en) == "3 min")
    #expect(ShortDuration.text(seconds: 3_900, localize: en) == "1 hr 5 min")
    #expect(ShortDuration.text(seconds: -5, localize: en) == "0 s")
  }
}
