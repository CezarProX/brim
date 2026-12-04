import Foundation
import Testing

@testable import Brim

/// The model's banner flows: what the card shows after a reply, in-place updates, the photo lookup
/// and voice messages, driven through a fake transport (nothing is sent anywhere).
@MainActor
private final class FileTransport: ReplyTransport {
  var texts: [String] = []
  var files: [URL] = []
  var fileResult: Result<Void, ReplyError> = .success(())
  func send(_ text: String, to item: NotificationContent) async -> Result<Void, ReplyError> {
    texts.append(text)
    return .success(())
  }
  func sendFile(_ file: URL, to item: NotificationContent) async -> Result<Void, ReplyError> {
    files.append(file)
    return fileResult
  }
}

@MainActor
@Suite(.serialized) struct MessagesBannerModelTests {
  private func chat(_ body: String, from title: String = "Sam") -> NotificationContent {
    NotificationContent(bundleID: NotificationApps.messages, appName: "Messages", title: title, body: body)
  }

  private func model(_ transport: FileTransport, voice: VoiceNoteRecorder? = nil) -> NotificationHUDModel {
    let settings = AppSettings(defaults: UserDefaults(suiteName: "qs-banner-\(UUID().uuidString)")!)
    settings.notificationHUDEnabled = true
    settings.notificationHUDDuration = 60
    return NotificationHUDModel(settings: settings, replies: ReplyCoordinator(messages: transport), voice: voice)
  }

  private func until(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
  }

  @Test func aReplyLeavesTheCardUpReadingYou() async throws {
    let m = model(FileTransport())
    m.ingest(chat("Come join us tomorrow!"))
    let card = try #require(m.current)
    m.reply("Save me a spot!", to: card)
    await until { m.sent[card.id] != nil }
    #expect(m.sent[card.id] == .text("Save me a spot!"))
    try await Task.sleep(for: .milliseconds(1100))
    // The card stays (it used to close 900 ms after a reply) and the bar's state is reset.
    #expect(m.current?.id == card.id)
    #expect(m.replyState == .idle)
    #expect(m.cardBodyHeight == NotificationCardMetrics.plain)
    m.stop()
  }

  @Test func aNewMessageInTheChatClearsTheSentLineAndThePhoto() async throws {
    let m = model(FileTransport())
    let photo = URL(fileURLWithPath: "/tmp/beach.jpg")
    m.databaseAccess = { .readable }  // the lookup only runs when the database can be read
    m.attachmentLookup = { $0.body == "Beach day was perfect!" ? photo : nil }
    m.ingest(chat("Beach day was perfect!"))
    let card = try #require(m.current)
    await until { m.attachments[card.id] != nil }
    m.togglePhoto(card)
    #expect(m.photoOpen == card.id)
    #expect(m.cardBodyHeight == NotificationCardMetrics.height(.init(replyBar: true, attachmentChip: true, photoOpen: true)))
    m.reply("Wow", to: card)
    await until { m.sent[card.id] != nil }
    m.ingest(chat("Come join us tomorrow!"))
    #expect(m.current?.id == card.id)
    #expect(m.current?.body == "Come join us tomorrow!")
    #expect(m.sent[card.id] == nil)
    #expect(m.attachments[card.id] == nil)
    #expect(m.photoOpen == nil)
    #expect(m.inbox.unread(for: card) == 1)  // the reply marked it read; one new since
    m.stop()
  }

  @Test func aLateLookupForAReplacedMessageIsDropped() async throws {
    let m = model(FileTransport())
    m.databaseAccess = { .readable }
    m.attachmentLookup = { item in
      guard item.body == "first" else { return nil }
      Thread.sleep(forTimeInterval: 0.3)
      return URL(fileURLWithPath: "/tmp/first.jpg")
    }
    m.ingest(chat("first"))
    let card = try #require(m.current)
    m.ingest(chat("second"))
    try await Task.sleep(for: .milliseconds(700))
    #expect(m.current?.body == "second")
    #expect(m.attachments[card.id] == nil)
    m.stop()
  }

  @Test func onlyTheAppsModelReadsMessagesDatabase() {
    let m = model(FileTransport())
    #expect(m.attachmentLookup(chat("x")) == nil)
  }

  @Test func aVoiceMessageGoesOutAsAFileAndShowsItsRow() async throws {
    let transport = FileTransport()
    let note = VoiceNote(url: URL(fileURLWithPath: "/tmp/voice.m4a"), duration: 2.2, levels: [0.3])
    let voice = VoiceNoteRecorder(previewState: .recorded(note), levels: [], elapsed: 0)
    let m = model(transport, voice: voice)
    m.ingest(chat("Done! See you at 10"))
    let card = try #require(m.current)
    #expect(m.holdsIslandOpen)  // a recording holds the card
    m.sendVoice(to: card)
    await until { voice.state == .idle }
    #expect(transport.files == [note.url])
    #expect(m.sent[card.id] == .audio(note))
    #expect(m.cardBodyHeight == NotificationCardMetrics.withReply)
    m.stop()
  }

  @Test func aVoiceMessageThatFailsStaysRecordedToRetry() async throws {
    let transport = FileTransport()
    transport.fileResult = .failure(.failed)
    let note = VoiceNote(url: URL(fileURLWithPath: "/tmp/voice.m4a"), duration: 2.2, levels: [0.3])
    let voice = VoiceNoteRecorder(previewState: .recorded(note), levels: [], elapsed: 0)
    let m = model(transport, voice: voice)
    m.ingest(chat("Done! See you at 10"))
    let card = try #require(m.current)
    m.sendVoice(to: card)
    await until { !transport.files.isEmpty && !voice.state.isBusy }
    #expect(voice.state == .recorded(note))
    #expect(m.sent[card.id] == nil)
    if case .failed = m.replyState {} else { Issue.record("expected a failure line, got \(m.replyState)") }
    m.stop()
  }

  @Test func whatsAppCannotSendFiles() async throws {
    let transport = FileTransport()
    let note = VoiceNote(url: URL(fileURLWithPath: "/tmp/voice.m4a"), duration: 2.2, levels: [])
    let voice = VoiceNoteRecorder(previewState: .recorded(note), levels: [], elapsed: 0)
    let m = model(transport, voice: voice)
    m.ingest(NotificationContent(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: "Mia", body: "hi"))
    let card = try #require(m.current)
    m.sendVoice(to: card)
    try await Task.sleep(for: .milliseconds(100))
    #expect(transport.files.isEmpty)
    #expect(voice.state == .recorded(note))
    m.stop()
  }
}
