import Foundation
import Testing

@testable import Brim

@Suite struct MessagesDatabaseAccessTests {
  @Test func errnoMapping() {
    typealias A = MessagesDatabaseAccess
    #expect(A.fromOpen(succeeded: true, errno: 0) == .readable)
    #expect(A.fromOpen(succeeded: false, errno: EPERM) == .denied)
    #expect(A.fromOpen(succeeded: false, errno: EACCES) == .denied)
    #expect(A.fromOpen(succeeded: false, errno: ENOENT) == .missing)
    #expect(A.fromOpen(succeeded: false, errno: EIO) == .denied)
  }

  @Test func probeOnAFileThatDoesNotExistIsMissing() {
    #expect(MessagesDatabaseAccess.probe(URL(fileURLWithPath: "/nonexistent/chat.db")) == .missing)
  }

  @Test func probeOnAReadableFileIsReadable() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)")
    try Data([1]).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(MessagesDatabaseAccess.probe(url) == .readable)
  }
}

@Suite struct MessagesAttachmentHintTests {
  private static let placeholders = [
    "Photo", "photo", "Image", "Picture", "1 Photo", "1 Image", "3 Photos", "12 Images", "Sent a photo", "Sent an image",
    "📷 Photo", "🖼 Image", "📷Photo", "  Photo  ", "Attachment: 1 Image", "Attachment: 2 Images", "Attachment: 1 Photo",
    "Attachment: 3 Photos", "\u{FFFC}", " \u{FFFC} ", "\u{FFFC}📷", "\u{FFFC}\u{FFFC}",
    "Poză", "poza", "Fotografie", "Imagine", "Atașament: 1 imagine", "Atașament: 3 imagini", "2 imagini", "2 poze",
    "3 fotografii", "Photo", "Pièce jointe : 1 image", "Foto", "Bild", "Anhang: 1 Bild", "Imagen",
    "Archivo adjunto: 1 imagen", "Immagine", "Allegato: 1 immagine", "Imagem", "Anexo: 1 imagem",
  ]

  @Test(arguments: placeholders) func isAPlaceholder(_ body: String) {
    #expect(MessagesAttachmentHint.classify(body) == .placeholder, "\(body)")
  }

  private static let texts = [
    "Attachment: 1 Video", "Attachment: 1 File", "Attachment: 1 Audio Message", "Look at this photo", "Hello \u{FFFC} there",
    "Photo of the beach", "Done! See you at 10", "👍", "Atașament: 1 videoclip", "Anhang: 1 Datei",
  ]

  @Test(arguments: texts) func isText(_ body: String) {
    #expect(MessagesAttachmentHint.classify(body) == .text, "\(body)")
  }

  @Test func emptyBodies() {
    #expect(MessagesAttachmentHint.classify("") == .empty)
    #expect(MessagesAttachmentHint.classify("  \n ") == .empty)
  }
}
