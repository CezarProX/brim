// L10n.swift
// Brim
//
// One lookup point for user-facing copy that is not a SwiftUI literal (menu items, alerts, HUD text
// built in code). English is the key, so a missing translation falls back to English by itself.

import Foundation

enum L10n {
  /// The bundle that holds the .lproj folders. Tests point this at a specific language folder with
  /// `L10n.$bundle.withValue(...)`: task-local, so tests running in parallel keep the main bundle.
  @TaskLocal static var bundle: Bundle = .main

  /// Looks `key` up in Localizable.strings; returns the key itself when there is no entry.
  static func tr(_ key: String) -> String {
    bundle.localizedString(forKey: key, value: key, table: nil)
  }

  /// `tr` with printf-style arguments, for keys such as "Page %lld of %lld".
  static func tr(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: fittingCounts(tr(key), arguments), locale: Locale.current, arguments: arguments)
  }

  // MARK: Romanian counts

  /// Romanian puts "de" between a number and its noun from 20 on: "19 note", "20 de note", "101 note",
  /// "120 de note" (CLDR's "other" category for integers).
  static func takesDe(_ count: Int) -> Bool {
    count != 0 && !(1...19).contains(count.magnitude % 100)
  }

  /// Translations write the "de" after a count ("%lld de note"); this drops it for a count that doesn't take
  /// it. Formats without " de " after an integer (every English one) come back unchanged.
  static func fittingCounts(_ format: String, _ arguments: [CVarArg]) -> String {
    guard format.contains(" de ") else { return format }
    var result = ""
    var index = format.startIndex
    var sequential = 0
    while index < format.endIndex {
      let character = format[index]
      result.append(character)
      index = format.index(after: index)
      guard character == "%", index < format.endIndex else { continue }
      // Position ("2$"), flags, width, precision and length, then the conversion character.
      var spec = ""
      while index < format.endIndex, "0123456789$.-+#lhqLzjt".contains(format[index]) {
        spec.append(format[index])
        index = format.index(after: index)
      }
      guard index < format.endIndex else { result += spec; break }
      let conversion = format[index]
      spec.append(conversion)
      index = format.index(after: index)
      result += spec
      guard conversion != "%" else { continue }
      let position = spec.firstIndex(of: "$").flatMap { Int(spec[..<$0]) }.map { $0 - 1 }
      let argument = position ?? sequential
      if position == nil { sequential += 1 }
      guard "diu".contains(conversion), format[index...].hasPrefix(" de "), argument < arguments.count,
        let count = arguments[argument] as? any BinaryInteger, !takesDe(Int(truncatingIfNeeded: count))
      else { continue }
      index = format.index(index, offsetBy: 3)  // " de" goes; the space before the noun stays
    }
    return result
  }
}
