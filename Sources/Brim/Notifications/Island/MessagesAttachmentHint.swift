// MessagesAttachmentHint.swift
// Brim
//
// Tells from a Messages notification's body alone whether the message is a picture: Messages shows
// the object-replacement character, or a word such as "Photo" or "Attachment: 1 Image" in the user's
// language. Used to decide when the "Photo" chip should show as locked (no Full Disk Access).

import Foundation

enum MessagesAttachmentHint: Equatable {
  case empty, placeholder, text

  static func classify(_ body: String) -> MessagesAttachmentHint {
    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return .empty }
    if isObjectOnly(trimmed) || isPhotoPhrase(trimmed) { return .placeholder }
    return .text
  }

  /// U+FFFC with nothing else but whitespace or emoji.
  private static func isObjectOnly(_ text: String) -> Bool {
    guard text.unicodeScalars.contains("\u{FFFC}") else { return false }
    return text.unicodeScalars.allSatisfy { scalar in
      scalar == "\u{FFFC}" || scalar.properties.isWhitespace || isEmoji(scalar)
    }
  }

  private static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.value == 0x200D || (0xFE00...0xFE0F).contains(scalar.value) { return true }
    return scalar.value > 0x7F && scalar.properties.isEmoji
  }

  private static func isPhotoPhrase(_ text: String) -> Bool {
    var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    // A camera or picture emoji in front, as some versions prefix the word.
    while let first = folded.unicodeScalars.first, isEmoji(first) {
      folded = String(folded.unicodeScalars.dropFirst())
    }
    folded = folded.trimmingCharacters(in: .whitespacesAndNewlines)
    let collapsed = folded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let range = NSRange(collapsed.startIndex..., in: collapsed)
    return pattern.firstMatch(in: collapsed, range: range) != nil
  }

  /// Nouns (folded: no case, no diacritics) that name a picture, singular and plural, per language.
  private static let nouns =
    "photos?|images?|pictures?|poza|poze|fotografie|fotografii|imagine|imagini|foto|fotos|bild|bilder|"
    + "imagen|imagenes|immagine|immagini|imagem|imagens"
  /// "Attachment" in each supported language.
  private static let attachment =
    "attachments?|atasament(?:e)?|piece jointe|pieces jointes|anhang|archivo adjunto|archivos adjuntos|"
    + "allegato|allegati|anexo|anexos"

  // swiftlint:disable:next force_try
  private static let pattern = try! NSRegularExpression(
    pattern: "^(?:(?:\\d+ )?(?:\(nouns))|sent an? (?:photo|image|picture)|(?:\(attachment)) ?: ?\\d+ (?:\(nouns)))$")
}
