import Foundation
import Testing
@testable import Brim

/// Reads the shipped Resources/<lang>.lproj tables straight from the repository.
private enum Tables {
  static let root: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  static func load(_ lang: String) -> [String: String] {
    let url = root.appendingPathComponent("Resources/\(lang).lproj/Localizable.strings")
    return (NSDictionary(contentsOf: url) as? [String: String]) ?? [:]
  }

  static func bundle(_ lang: String) -> Bundle? {
    Bundle(path: root.appendingPathComponent("Resources/\(lang).lproj").path)
  }

  /// Decodes the escapes a Swift literal uses so it can be compared with the table's real characters.
  static func unescape(_ literal: String) -> String {
    var out = literal.replacingOccurrences(of: "\\\"", with: "\"")
    let unicode = try! NSRegularExpression(pattern: #"\\u\{([0-9A-Fa-f]+)\}"#)
    for match in unicode.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
      guard let whole = Range(match.range, in: out), let hex = Range(match.range(at: 1), in: out),
            let value = UInt32(out[hex], radix: 16), let scalar = Unicode.Scalar(value) else { continue }
      out.replaceSubrange(whole, with: String(Character(scalar)))
    }
    return out
  }

  /// The app's Swift files with `//` comments removed (a string inside a comment is not copy).
  static func sources() -> [(name: String, text: String)] {
    let folder = root.appendingPathComponent("Sources/Brim")
    let comment = try! NSRegularExpression(pattern: #"(?m)^\s*//.*$"#)
    var files: [(String, String)] = []
    let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    for case let url as URL in walker ?? NSEnumerator() where url.pathExtension == "swift" {
      guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
      let range = NSRange(text.startIndex..., in: text)
      files.append((url.lastPathComponent, comment.stringByReplacingMatches(in: text, range: range, withTemplate: "")))
    }
    return files
  }

  /// A string literal (group 1) right after a call or argument that shows it to the user: SwiftUI
  /// controls (whose literals are `LocalizedStringKey`s), `L10n.tr`, island flashes, tooltips,
  /// VoiceOver labels and the app's own settings helpers.
  static let userFacingLiteral = try! NSRegularExpression(
    pattern: #"(?:\b(?:Text|Toggle|Button|Label|Section|Picker|Stepper|LabeledContent|DisclosureGroup|TextField|Menu"#
      + #"|SettingsSection|SettingsFootnote|SettingsButtonRow|TourRow|TourChoiceRow|DropletShortcutField)\(\s*(?:title:\s*)?"#
      + #"|String\(localized:\s*|L10n\.tr\(\s*|IslandFlashCenter\.shared\.show\(\s*"#
      + #"|\.(?:help|navigationTitle|accessibilityLabel|accessibilityValue|accessibilityHint)\(\s*"#
      + #"|\b(?:help|footer|subtitle|detail|shortTitle):\s*)"((?:[^"\\\n]|\\.)*)""#)

  /// `case .x: "Title"` / `case .x: return "Title"`: the copy enums hand to `Text(title)`.
  static let enumCopy = try! NSRegularExpression(
    pattern: #"(?m)\bcase \.?\w+(?:, \.?\w+)*: (?:return )?"((?:[^"\\\n]|\\.)*)"\s*$"#)

  static func literals(_ pattern: NSRegularExpression) -> [(file: String, literal: String)] {
    var found: [(String, String)] = []
    for (name, text) in sources() {
      let range = NSRange(text.startIndex..., in: text)
      for match in pattern.matches(in: text, range: range) {
        guard let r = Range(match.range(at: 1), in: text) else { continue }
        found.append((name, String(text[r])))
      }
    }
    return found
  }

  static func hasWords(_ text: String) -> Bool { text.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil }

  /// Every non-interpolated literal that is shown as is.
  static func swiftUILiterals() -> Set<String> {
    Set(literals(userFacingLiteral).map(\.literal).filter { !$0.contains("\\(") && hasWords($0) }.map(unescape))
  }

  /// The pieces of an interpolated literal around each `\( ... )`, or nil when it has none or a
  /// nested literal makes it unreadable here.
  static func interpolationPieces(_ literal: String) -> [String]? {
    var pieces: [String] = [], current = "", depth = 0
    var index = literal.startIndex
    while index < literal.endIndex {
      let next = literal.index(after: index)
      if depth == 0, literal[index] == "\\", next < literal.endIndex, literal[next] == "(" {
        pieces.append(current); current = ""; depth = 1; index = literal.index(after: next); continue
      }
      if depth > 0 {
        if literal[index] == "(" { depth += 1 }
        if literal[index] == ")" { depth -= 1 }
        if literal[index] == "\"" { return nil }
      } else {
        current.append(literal[index])
      }
      index = next
    }
    guard depth == 0, !pieces.isEmpty else { return nil }
    return pieces + [current]
  }

  /// The table key SwiftUI (or `L10n.tr` with a format) would use, with any specifier accepted.
  static func formatKeyPattern(_ pieces: [String]) -> NSRegularExpression {
    let specifier = #"%(?:\d\$)?(?:@|lld|ld|d|lf|f|\.\d+f|llu|lu|u)"#
    let body = pieces.map { NSRegularExpression.escapedPattern(for: unescape($0).replacingOccurrences(of: "%", with: "%%")) }
    return try! NSRegularExpression(pattern: "^" + body.joined(separator: specifier) + "$")
  }
}

@Suite("Localization")
struct LocalizationTests {
  @Test func bothLanguagesShipTheSameKeys() {
    let en = Tables.load("en"), ro = Tables.load("ro")
    #expect(!en.isEmpty)
    #expect(Set(en.keys) == Set(ro.keys))
    #expect(ro.values.allSatisfy { !$0.isEmpty })
  }

  @Test func englishIsTheIdentity() {
    let en = Tables.load("en")
    #expect(en.allSatisfy { $0.key == $0.value })
  }

  @Test func romanianActuallyTranslates() {
    let en = Tables.load("en"), ro = Tables.load("ro")
    let changed = en.keys.filter { ro[$0] != $0 }.count
    #expect(Double(changed) / Double(en.count) > 0.85)
  }

  @Test func formatSpecifiersSurviveTranslation() {
    let ro = Tables.load("ro")
    for (key, value) in ro where key.contains("%") {
      let count: (String) -> Int = { $0.components(separatedBy: "%").count }
      #expect(count(key) == count(value), "placeholder mismatch in \(key)")
    }
  }

  @Test func everyUserFacingLiteralIsInTheTable() {
    let ro = Tables.load("ro")
    let missing = Tables.swiftUILiterals().filter { ro[$0] == nil }.sorted()
    #expect(Tables.swiftUILiterals().count > 300)
    #expect(missing.isEmpty, "Missing from Localizable.strings: \(missing)")
  }

  /// `Text("Saved \(n) files")` looks up "Saved %lld files"; without that entry the copy stays English.
  @Test func everyInterpolatedLiteralHasAFormatKey() {
    let ro = Tables.load("ro")
    let keys = Array(ro.keys)
    var checked = 0
    var missing: [String] = []
    for (file, literal) in Tables.literals(Tables.userFacingLiteral) {
      guard let pieces = Tables.interpolationPieces(literal), pieces.contains(where: Tables.hasWords) else { continue }
      checked += 1
      let pattern = Tables.formatKeyPattern(pieces)
      let found = keys.contains { pattern.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
      if !found { missing.append("\(file): \(literal)") }
    }
    #expect(checked > 50)
    #expect(missing.isEmpty, "No format key for: \(missing.sorted())")
  }

  /// Enum copy (`case .x: "Title"`) reaches the screen through `Text(title)`, which looks it up.
  @Test func enumCopyIsInTheTable() {
    let ro = Tables.load("ro")
    // Names that read the same in every language.
    let names: Set = ["English", "Română", "FaceTime", "WhatsApp", "Clipy", "Maccy", "Raycast", "FFmpeg", "Ghostscript"]
    let missing = Tables.literals(Tables.enumCopy)
      .map { (file: $0.file, text: Tables.unescape($0.literal)) }
      .filter { !$0.text.contains("\\(") && $0.text.first?.isUppercase == true }
      .filter { $0.text.range(of: "[a-z]{2}", options: .regularExpression) != nil && !names.contains($0.text) }
      .filter { ro[$0.text] == nil }
      .map { "\($0.file): \($0.text)" }
    #expect(missing.isEmpty, "Missing from Localizable.strings: \(missing.sorted())")
  }

  /// `NSMenuItem` does not localize its title: every one goes through `L10n.tr`.
  @Test func menuItemTitlesAreLookedUp() {
    let bare = try! NSRegularExpression(pattern: #"NSMenuItem\(\s*title:\s*""#)
    let offenders = Tables.sources().filter { bare.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil }
    #expect(offenders.isEmpty, "Wrap these NSMenuItem titles in L10n.tr: \(offenders.map(\.name))")
  }

  @Test func romanianCopyHasNoEmDash() {
    let en = Tables.load("en"), ro = Tables.load("ro")
    let added = ro.filter { en[$0.key] != nil && $0.value.contains("—") && !$0.key.contains("—") }
    #expect(added.isEmpty, "Em-dash added in Romanian: \(added.keys.sorted())")
  }

  @Test func lookupReturnsRomanianAndFallsBackToEnglish() throws {
    let ro = try #require(Tables.bundle("ro"))
    L10n.$bundle.withValue(ro) {
      #expect(L10n.tr("Cancel") == "Anulează")
      #expect(L10n.tr("Page %lld of %lld", 2, 5) == "Pagina 2 din 5")
      #expect(L10n.tr("A string nobody translated") == "A string nobody translated")
    }
  }

  @Test func romanianPutsDeBetweenTwentyOrMoreAndTheNoun() throws {
    #expect([0, 1, 2, 19, 101, 119, 1_015].allSatisfy { !L10n.takesDe($0) })
    #expect([20, 25, 99, 100, 120, 500, 1_000, 200_000].allSatisfy(L10n.takesDe))
    let ro = try #require(Tables.bundle("ro"))
    L10n.$bundle.withValue(ro) {
      #expect(L10n.tr("You have %lld notes. Delete one to make room for a new note.", 500).hasPrefix("Ai 500 de note."))
      #expect(L10n.tr("%lld files", 3) == "3 fișiere")
      #expect(L10n.tr("%lld files", 20) == "20 de fișiere")
      #expect(L10n.tr("%lld files", 101) == "101 fișiere")
      // Positional arguments, and an earlier "de" that is not about the count.
      #expect(L10n.tr("%@ wants to send %lld files", "Ana", 40) == "Ana vrea să trimită 40 de fișiere")
      #expect(L10n.tr("%@ wants to send %lld files", "Ana", 4) == "Ana vrea să trimită 4 fișiere")
      #expect(L10n.tr("Copied %lld times", 3) == "Copiat de 3 ori")
      #expect(L10n.tr("Copied %lld times", 30) == "Copiat de 30 de ori")
    }
    // English has no "de" to drop.
    #expect(L10n.fittingCounts("%lld files", [3]) == "%lld files")
  }

  @Test func languageChoiceMapsToAppleLanguages() {
    #expect(AppLanguage.system.appleLanguages == nil)
    #expect(AppLanguage.romanian.appleLanguages == ["ro"])
    #expect(AppLanguage.resolve(preferred: ["ro-RO", "en-US"]) == "ro")
    #expect(AppLanguage.resolve(preferred: ["fr-FR"]) == "en")
  }

  @Test func languageChoicePersistsAndWritesOverride() throws {
    let suite = UserDefaults(suiteName: "loc-test-\(UUID().uuidString)")!
    AppSettings.applyLanguageOverride(.romanian, to: suite)
    #expect(suite.stringArray(forKey: "AppleLanguages") == ["ro"])
    AppSettings.applyLanguageOverride(.system, to: suite)
    #expect(suite.stringArray(forKey: "AppleLanguages") != ["ro"])
  }
}
