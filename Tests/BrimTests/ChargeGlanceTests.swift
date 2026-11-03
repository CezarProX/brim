import Testing

@testable import Brim

struct ChargeGlanceTests {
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
    #expect(ChargeGlance.timeText(minutes: 80) == "1 hr 20 min until full")
    #expect(ChargeGlance.timeText(minutes: 60) == "1 hr until full")
    #expect(ChargeGlance.timeText(minutes: 12) == "12 min until full")
    #expect(ChargeGlance.timeText(minutes: nil) == "Calculating…")
    #expect(ChargeGlance.timeText(minutes: 0) == "Calculating…")
  }

  @Test func detailJoinsTimeAndWattage() {
    #expect(ChargeGlance.detail(reading(40, toFull: 80, watts: 96)) == "1 hr 20 min until full · 96 W")
    #expect(ChargeGlance.detail(reading(40, watts: 96)) == "Calculating… · 96 W")
    #expect(ChargeGlance.detail(reading(40, toFull: 25)) == "25 min until full")
    #expect(ChargeGlance.detail(reading(80, charging: false, watts: 65)) == "Plugged in · 65 W")
    #expect(ChargeGlance.detail(reading(55, power: false, charging: false, watts: 65)) == "")
    #expect(ChargeGlance.title(reading(80, charging: false)) == "Charging on hold")
    #expect(ChargeGlance.title(reading(100, charging: false)) == "Fully charged")
  }

  @Test func slowHintNamesTheWattage() {
    #expect(ChargeGlance.slowHint(watts: 30) == "Charging slowly · 30 W is low for this Mac")
  }

  @Test func shortDurations() {
    #expect(ShortDuration.text(seconds: 41) == "41 s")
    #expect(ShortDuration.text(seconds: 59.9) == "59 s")
    #expect(ShortDuration.text(seconds: 180) == "3 min")
    #expect(ShortDuration.text(seconds: 3_900) == "1 hr 5 min")
    #expect(ShortDuration.text(seconds: -5) == "0 s")
  }
}
