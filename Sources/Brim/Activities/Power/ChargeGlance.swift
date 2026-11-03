import Foundation

/// What the Mac's battery and its adapter report, read from public IOKit power-source data.
struct ChargeReading: Equatable, Sendable {
  var percent: Int
  var externalPower: Bool
  var isCharging: Bool
  var isCharged = false
  /// macOS's own estimate in minutes; nil while it is still calculating (IOPS reports -1, or 0).
  var minutesToFull: Int?
  /// The adapter's rated power, when macOS knows it.
  var adapterWatts: Int?
}

/// The four honest states of a Mac battery, in the words of the macOS battery menu.
enum ChargeState: Equatable, Sendable {
  case charging, onHold, full, onBattery

  init(_ reading: ChargeReading) {
    if !reading.externalPower {
      self = .onBattery
    } else if reading.isCharging {
      self = .charging
    } else if reading.isCharged || reading.percent >= 100 {
      self = .full
    } else {
      // On power below 100% but not charging: Optimized Charging, a charge limit, or heat. macOS
      // does not say which, so neither do we.
      self = .onHold
    }
  }
}

/// Which adapter a Mac laptop is designed around, for the "Charging slowly" hint.
enum MacPowerClass: Equatable, Sendable {
  /// MacBook Air and the 13-inch MacBook Pro: 30 to 67 W adapters, happy on 30 W.
  case light
  /// 14-inch MacBook Pro: 70 or 96 W.
  case pro14
  /// 16-inch MacBook Pro: 140 W.
  case pro16

  /// Below this the Mac charges slowly, or drains under load while plugged in.
  var slowBelowWatts: Int {
    switch self {
    case .light: 27
    case .pro14: 60
    case .pro16: 90
    }
  }

  /// Known model identifiers first; for a model newer than this table, more than four performance
  /// cores means a Pro or Max chip. An unknown Mac falls back to `.light`, so it is never warned wrongly.
  static func identify(model: String, performanceCores: Int?) -> MacPowerClass {
    if let known = table[model] { return known }
    if model.hasPrefix("MacBookAir") { return .light }
    if let cores = performanceCores, cores > 4 { return .pro14 }
    return .light
  }

  private static let table: [String: MacPowerClass] = {
    var table: [String: MacPowerClass] = [:]
    let pro14 = ["MacBookPro18,3", "MacBookPro18,4", "Mac14,5", "Mac14,9", "Mac15,3", "Mac15,6", "Mac15,8",
                 "Mac15,10", "Mac16,1", "Mac16,6", "Mac16,8"]
    let pro16 = ["MacBookPro16,1", "MacBookPro16,4", "MacBookPro18,1", "MacBookPro18,2", "Mac14,6", "Mac14,10",
                 "Mac15,7", "Mac15,9", "Mac15,11", "Mac16,5", "Mac16,7"]
    let light = ["MacBookPro17,1", "Mac14,7", "MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13",
                 "Mac16,12", "Mac16,13"]
    for model in pro14 { table[model] = .pro14 }
    for model in pro16 { table[model] = .pro16 }
    for model in light { table[model] = .light }
    return table
  }()
}

/// Pure wording and rules for Charge Glance: time to full, adapter wattage, the slow-charger hint.
enum ChargeGlance {
  /// The adapter is too weak for this Mac, and it matters: on power and not yet full.
  static func isSlow(_ reading: ChargeReading, mac: MacPowerClass) -> Bool {
    guard let watts = reading.adapterWatts, reading.externalPower else { return false }
    let state = ChargeState(reading)
    return (state == .charging || state == .onHold) && isSlow(watts: watts, mac: mac)
  }

  static func isSlow(watts: Int, mac: MacPowerClass) -> Bool { watts > 0 && watts < mac.slowBelowWatts }

  // The wording takes its string lookup as a parameter (L10n in the app), so tests can pin English
  // without racing other suites that switch the shared L10n bundle.

  static func title(_ reading: ChargeReading, localize: Localize = L10n.tr) -> String {
    switch ChargeState(reading) {
    case .charging: localize("Charging")
    case .onHold: localize("Charging on hold")
    case .full: localize("Fully charged")
    case .onBattery: localize("On battery")
    }
  }

  /// "1 hr 20 min until full · 96 W". The time only while charging; the wattage whenever known.
  static func detail(_ reading: ChargeReading, localize: Localize = L10n.tr) -> String {
    let state = ChargeState(reading)
    let lead: String? =
      switch state {
      case .charging: timeText(minutes: reading.minutesToFull, localize: localize)
      case .onHold, .full: localize("Plugged in")
      case .onBattery: nil
      }
    let watts = state == .onBattery ? nil : reading.adapterWatts.flatMap { wattsText($0, localize: localize) }
    return [lead, watts].compactMap { $0 }.joined(separator: " · ")
  }

  /// "1 hr 20 min until full", or "Calculating…" until macOS has an estimate.
  static func timeText(minutes: Int?, localize: Localize = L10n.tr) -> String {
    guard let minutes, minutes > 0 else { return localize("Calculating…") }
    return fill(localize("%@ until full"), ShortDuration.text(minutes: minutes, localize: localize))
  }

  static func wattsText(_ watts: Int, localize: Localize = L10n.tr) -> String? {
    watts > 0 ? fill(localize("%lld W"), watts) : nil
  }

  /// The gentle line under a weak adapter: "Charging slowly · 30 W is low for this Mac".
  static func slowHint(watts: Int, localize: Localize = L10n.tr) -> String {
    fill(localize("Charging slowly · %lld W is low for this Mac"), watts)
  }
}

/// A string-table lookup: `L10n.tr` in the app, the identity (English) in tests.
typealias Localize = (String) -> String

fileprivate func fill(_ template: String, _ arguments: CVarArg...) -> String {
  String(format: template, locale: Locale.current, arguments: arguments)
}

/// "45 s", "12 min", "1 hr 20 min": the battery menu's style, shared by Charge Glance and the privacy ledger.
enum ShortDuration {
  static func text(minutes: Int, localize: Localize = L10n.tr) -> String {
    let hours = minutes / 60, rest = minutes % 60
    if hours == 0 { return fill(localize("%lld min"), rest) }
    return rest == 0 ? fill(localize("%lld hr"), hours) : fill(localize("%lld hr %lld min"), hours, rest)
  }

  /// Seconds under a minute, then whole minutes (rounded down) and hours.
  static func text(seconds: TimeInterval, localize: Localize = L10n.tr) -> String {
    let whole = max(0, Int(seconds))
    return whole < 60 ? fill(localize("%lld s"), whole) : text(minutes: whole / 60, localize: localize)
  }
}
