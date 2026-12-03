import Foundation
import Testing

@testable import Brim

// MARK: - Pill slider mapping

struct AudioPillMathTests {
  @Test func fillIsValueOverMaximum() {
    #expect(AudioPillMath.fraction(0.38, maximum: 1) == 0.38)
    #expect(AudioPillMath.fraction(1, maximum: 1) == 1)
    #expect(AudioPillMath.fraction(1, maximum: 2) == 0.5, "with boost on, 100% sits mid-pill")
    #expect(AudioPillMath.fraction(1.6, maximum: 2) == 0.8)
    #expect(AudioPillMath.fraction(3, maximum: 2) == 1)
    #expect(AudioPillMath.fraction(-1, maximum: 1) == 0)
    #expect(AudioPillMath.fraction(.nan, maximum: 1) == 0)
    #expect(AudioPillMath.fraction(0.5, maximum: 0) == 0)
  }

  @Test func dragPositionMapsAcrossTheWholePill() {
    #expect(AudioPillMath.value(atX: 0, width: 400, maximum: 1) == 0)
    #expect(AudioPillMath.value(atX: 152, width: 400, maximum: 1) == 0.38)
    #expect(AudioPillMath.value(atX: 400, width: 400, maximum: 1) == 1)
    #expect(AudioPillMath.value(atX: 300, width: 400, maximum: 2) == 1.5)
  }

  @Test func dragsPastTheEndsClamp() {
    #expect(AudioPillMath.value(atX: -40, width: 400, maximum: 1) == 0)
    #expect(AudioPillMath.value(atX: 520, width: 400, maximum: 1) == 1)
    #expect(AudioPillMath.value(atX: 520, width: 400, maximum: 2) == 2)
    #expect(AudioPillMath.value(atX: 10, width: 0, maximum: 1) == 0)
  }

  @Test func boostHasADetentAtOneHundredPercent() {
    #expect(AudioPillMath.value(atX: 206, width: 400, maximum: 2) == 1, "203% of half-way snaps to 100%")
    #expect(AudioPillMath.value(atX: 194, width: 400, maximum: 2) == 1)
    #expect(AudioPillMath.value(atX: 230, width: 400, maximum: 2) == 1.15)
    #expect(AudioPillMath.value(atX: 396, width: 400, maximum: 1) == 0.99, "no detent without boost")
  }

  @Test func unityMarkOnlyWithBoost() {
    #expect(AudioPillMath.unityMark(maximum: 1) == nil)
    #expect(AudioPillMath.unityMark(maximum: 2) == 0.5)
  }

  @Test func stepsForKeyboardAndVoiceOver() {
    #expect(AudioPillMath.step(0.5, up: true, maximum: 1) == 0.55)
    #expect(AudioPillMath.step(0.98, up: true, maximum: 1) == 1)
    #expect(AudioPillMath.step(0.02, up: false, maximum: 1) == 0)
    #expect(AudioPillMath.step(1.98, up: true, maximum: 2) == 2)
  }
}

// MARK: - Model: reset all and system devices

private struct OneLister: AudioProcessListing {
  var list: [AudioProcessInfo]
  func processes() -> [AudioProcessInfo] { list }
}

private final class Directory: AudioDeviceListing, @unchecked Sendable {
  var all: [AudioDeviceRef]
  var defaultOut: String?
  var defaultIn: String?
  var switched: [(String, Bool)] = []
  init(_ all: [AudioDeviceRef], out: String?, input: String?) { self.all = all; defaultOut = out; defaultIn = input }
  func devices() -> [AudioDeviceRef] { all }
  func defaultDevice(input: Bool) -> AudioDeviceRef? { all.first { $0.uid == (input ? defaultIn : defaultOut) } }
  func setDefault(_ device: AudioDeviceRef, input: Bool) -> Bool {
    switched.append((device.uid, input))
    if input { defaultIn = device.uid } else { defaultOut = device.uid }
    return true
  }
}

@MainActor
private final class Engine: AppVolumeApplying {
  var applied: [String: Float] = [:]
  var activeAppIDs: Set<String> { Set(applied.keys) }
  func apply(appID: String, processes: [UInt32], gain: Float, outputUID: String?) throws { applied[appID] = gain }
  func release(appID: String) { applied[appID] = nil }
  func releaseAll() { applied = [:] }
  func defaultOutputChanged() {}
}

private func ref(_ uid: String, output: Bool, input: Bool, aggregate: Bool = false) -> AudioDeviceRef {
  AudioDeviceRef(id: UInt32(uid.count), uid: uid, name: uid.capitalized, isOutput: output, isInput: input,
                 isAirPlay: false, isBluetooth: false, isAggregate: aggregate)
}

@MainActor
@Suite(.serialized)
struct AudioControlHeaderModelTests {
  private func make() -> (AudioControlModel, Engine, Directory, AppSettings) {
    let settings = AppSettings(defaults: UserDefaults(suiteName: "audio-pill-\(UUID().uuidString)")!)
    let engine = Engine()
    let directory = Directory(
      [ref("spk", output: true, input: false), ref("pods", output: true, input: true), ref("mic", output: false, input: true),
       ref("agg", output: true, input: true, aggregate: true)],
      out: "spk", input: "mic")
    let processes = ["com.a.One", "com.b.Two"].enumerated().map {
      AudioProcessInfo(objectID: UInt32($0.offset + 1), pid: Int32($0.offset + 10), bundleID: $0.element, isRunningOutput: true, isRunningInput: false)
    }
    let model = AudioControlModel(lister: OneLister(list: processes), directory: directory, engine: engine, settings: settings, appName: { $0 })
    model.refresh()
    return (model, engine, directory, settings)
  }

  @Test func resetAllPutsEveryAppBackToUntouched() {
    let (model, engine, _, settings) = make()
    #expect(!model.canResetAll)
    model.setSlider("com.a.One", 0.4)
    model.toggleMute("com.b.Two")
    model.setOutput("com.b.Two", uid: "pods")
    #expect(model.canResetAll)
    #expect(engine.applied.count == 2)
    model.resetAll()
    let neutral = model.rows.allSatisfy(\.isNeutral)
    #expect(neutral)
    #expect(engine.applied.isEmpty, "untouched audio needs no tap")
    #expect(settings.audioSavedAppSettings.isEmpty, "nothing is remembered after a reset")
    #expect(!model.canResetAll)
  }

  @Test func inputsAndOutputsAreListedWithTheirDefaults() {
    let (model, _, _, _) = make()
    #expect(model.outputs.map(\.uid) == ["spk", "pods"])
    #expect(model.inputs.map(\.uid) == ["pods", "mic"])
    #expect(model.defaultOutputUID == "spk")
    #expect(model.defaultInputUID == "mic")
  }

  @Test func choosingSystemDevicesSwitchesTheMacDefaults() {
    let (model, _, directory, _) = make()
    model.setSystemOutput(model.outputs[1])
    #expect(directory.switched.last?.0 == "pods" && directory.switched.last?.1 == false)
    #expect(model.defaultOutputUID == "pods")
    model.setSystemInput(model.inputs[0])
    #expect(directory.switched.last?.0 == "pods" && directory.switched.last?.1 == true)
    #expect(model.defaultInputUID == "pods")
  }
}
