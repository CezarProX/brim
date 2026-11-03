import Foundation
import IOKit.ps

/// The Mac's charge, live. macOS posts a power-source notification whenever the level, the estimate
/// or the adapter changes, so this never polls. It starts on first use (a charging HUD card or the
/// battery widget) and then stays registered; the callback costs nothing between changes.
@MainActor
final class ChargeStatusModel: ObservableObject {
  static let shared = ChargeStatusModel()
  @Published private(set) var reading: ChargeReading?
  /// The adapter class this Mac is designed around, for the "Charging slowly" hint.
  let macClass: MacPowerClass
  private var source: CFRunLoopSource?
  private let readsHardware: Bool
  private var pinned = false

  /// `reading` seeds previews and tests; the app uses `shared`, which reads the hardware.
  init(reading: ChargeReading? = nil, macClass: MacPowerClass? = nil) {
    readsHardware = reading == nil
    self.reading = reading
    self.macClass = macClass ?? Self.currentMacClass
  }

  /// Shows `reading` instead of the hardware (previews and render tests); nil goes back to the hardware.
  func preview(_ reading: ChargeReading?) {
    pinned = reading != nil
    self.reading = reading ?? (source == nil ? nil : Self.read())
  }

  /// Registers for power-source changes once and reads the current state.
  func start() {
    guard readsHardware, !pinned, source == nil else { return }
    register()
    refresh()
  }

  private func register() {
    guard readsHardware, source == nil else { return }
    let callback: IOPowerSourceCallbackType = { _ in
      Task { @MainActor in ChargeStatusModel.shared.refresh() }
    }
    guard let made = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() else { return }
    source = made
    CFRunLoopAddSource(CFRunLoopGetMain(), made, .defaultMode)
  }

  private var refreshing = false
  private var refreshAgain = false

  /// Reads off the main thread: IOKit asks powerd, which is slowest while an adapter is negotiating.
  /// A change that arrives during a read is read once more after it.
  func refresh() {
    guard readsHardware, !pinned else { return }
    guard !refreshing else { refreshAgain = true; return }
    refreshing = true
    Task {
      let next = await Self.readOffMain()
      refreshing = false
      if !pinned, next != reading { reading = next }
      if refreshAgain {
        refreshAgain = false
        refresh()
      }
    }
  }

  var isSlow: Bool { reading.map { ChargeGlance.isSlow($0, mac: macClass) } ?? false }

  /// A fresh reading (read off the main thread) for the charging flash's card, and the live model
  /// behind it from here on.
  func snapshotForFlash() async -> ChargeReading? {
    guard readsHardware, !pinned else { return reading }
    register()
    let next = await Self.readOffMain()
    if !pinned, next != reading { reading = next }
    return reading
  }

  /// A weak adapter keeps the flash up a little longer, so its card is there to hover.
  func flashDuration(for snapshot: ChargeReading?) -> TimeInterval {
    snapshot.map { ChargeGlance.isSlow($0, mac: macClass) } == true ? 4 : 2.6
  }

  // MARK: Reading

  nonisolated static let currentMacClass = MacPowerClass.identify(
    model: sysctlString("hw.model") ?? "", performanceCores: sysctlInt("hw.perflevel0.physicalcpu"))

  /// The internal battery from `IOPSCopyPowerSourcesInfo`, with the adapter's watts from
  /// `IOPSCopyExternalPowerAdapterDetails`. Nil on a Mac without a battery.
  nonisolated static func read() -> ChargeReading? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in sources {
      guard
        let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
        values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
        let current = values[kIOPSCurrentCapacityKey] as? Int,
        let maximum = values[kIOPSMaxCapacityKey] as? Int,
        let percent = DeviceBattery.percentage(current: current, maximum: maximum)
      else { continue }
      let external = values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
      let toFull = values[kIOPSTimeToFullChargeKey] as? Int
      return ChargeReading(
        percent: percent, externalPower: external, isCharging: values[kIOPSIsChargingKey] as? Bool ?? false,
        isCharged: values[kIOPSIsChargedKey] as? Bool ?? false,
        minutesToFull: toFull.flatMap { $0 > 0 ? $0 : nil },
        adapterWatts: external ? adapterWatts() : nil)
    }
    return nil
  }

  nonisolated static func readOffMain() async -> ChargeReading? {
    await Task.detached(priority: .utility) { read() }.value
  }

  nonisolated static func adapterWatts() -> Int? {
    guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
      let watts = details[kIOPSPowerAdapterWattsKey] as? Int, watts > 0, watts < 1_000
    else { return nil }
    return watts
  }

  private nonisolated static func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0, size < 256 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer)
  }

  private nonisolated static func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
  }
}
