import Foundation
import Testing

@testable import Brim

private final class AccessBox: @unchecked Sendable {
  private let lock = NSLock()
  private var value: MessagesDatabaseAccess
  init(_ value: MessagesDatabaseAccess) { self.value = value }
  var current: MessagesDatabaseAccess {
    get { lock.withLock { value } }
    set { lock.withLock { value = newValue } }
  }
}

@MainActor
@Suite struct MessagesLockedPhotoModelTests {
  private func model(_ access: AccessBox, showBody: Bool = true) -> NotificationHUDModel {
    let prefs = AppSettings(defaults: UserDefaults(suiteName: "qs-lock-\(UUID().uuidString)")!)
    prefs.notificationHUDEnabled = true
    prefs.notificationHUDShowBody = showBody
    let model = NotificationHUDModel(settings: prefs)
    model.databaseAccess = { access.current }
    return model
  }

  private func messages(_ body: String, title: String = "Sam") -> NotificationContent {
    NotificationContent(bundleID: NotificationApps.messages, appName: "Messages", title: title, body: body)
  }

  @Test func deniedWithAPictureBodyLocksTheCard() throws {
    let model = model(AccessBox(.denied))
    model.ingest(messages("Attachment: 1 Image"))
    #expect(model.lockedPhotos == [try #require(model.current?.id)])
    model.dismiss()
    #expect(model.lockedPhotos.isEmpty)
    model.stop()
  }

  @Test func deniedWithATextBodyDoesNotLock() {
    let model = model(AccessBox(.denied))
    model.ingest(messages("See you at 10"))
    #expect(model.lockedPhotos.isEmpty)
    model.stop()
  }

  @Test func missingDatabaseNeverLocks() {
    let model = model(AccessBox(.missing))
    model.ingest(messages("Attachment: 1 Image"))
    #expect(model.lockedPhotos.isEmpty)
    model.stop()
  }

  @Test func previewsOffMeansNoLock() {
    let model = model(AccessBox(.denied), showBody: false)
    model.ingest(messages("Attachment: 1 Image"))
    #expect(model.lockedPhotos.isEmpty)
    model.stop()
  }

  @Test func otherAppsNeverLock() {
    let model = model(AccessBox(.denied))
    model.ingest(NotificationContent(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", title: "Mia", body: "Photo"))
    #expect(model.lockedPhotos.isEmpty)
    model.stop()
  }

  @Test func grantingAccessDropsTheLockAndLooksTheCardUp() async throws {
    let access = AccessBox(.denied)
    let model = model(access)
    model.attachmentLookup = { _ in URL(fileURLWithPath: "/tmp/found.jpg") }
    model.ingest(messages("Photo"))
    let id = try #require(model.current?.id)
    #expect(model.lockedPhotos == [id])
    access.current = .readable
    model.refreshPhotoAccess()
    #expect(model.lockedPhotos.isEmpty)
    try await Task.sleep(for: .milliseconds(300))
    #expect(model.attachments[id] != nil)
    model.stop()
  }

  @Test func theLockedCardIsTallerThanAPlainOne() {
    typealias M = NotificationCardMetrics
    #expect(M.height(M.Layout(replyBar: true, lockedPhoto: true)) == M.withReply + M.lockedRow)
    #expect(M.height(M.Layout(replyBar: true, lockedPhoto: true, sent: .text("x"))) == M.plain)
  }

  @Test func fullDiskAccessPermissionStates() {
    #expect(PermissionsModel.fullDiskAccessState(.readable) == .granted)
    #expect(PermissionsModel.fullDiskAccessState(.missing) == .unknown)
    #expect(PermissionsModel.fullDiskAccessState(.denied) == .notGranted)
    for state in [PermissionState.granted, .notGranted, .unknown] {
      #expect(PermissionGrantStep.next(for: .fullDiskAccess, state: state, alreadyAsked: false) == .openSettings)
    }
    #expect(PermissionKind.allCases.last == .fullDiskAccess)
  }
}
