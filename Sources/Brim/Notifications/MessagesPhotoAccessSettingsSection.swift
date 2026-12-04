// MessagesPhotoAccessSettingsSection.swift
// Brim
//
// Settings: whether Brim may read Messages' database, which is what shows photos from Messages
// notifications in the island. Brim never prompts for it; the button opens System Settings.

import AppKit
import SwiftUI

struct MessagesPhotoAccessSettingsSection: View {
  @State private var access: MessagesDatabaseAccess = .missing

  var body: some View {
    SettingsSection(
      "Photos in Messages",
      // swiftlint:disable:next line_length
      footer: "Photos in Messages notifications need Full Disk Access, because macOS keeps them in the Messages database. Brim reads only the attachment of the message being shown, and nothing leaves this Mac."
    ) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Full Disk Access").font(.body.weight(.medium))
          Text(Self.status(access)).font(.caption).foregroundStyle(access == .readable ? .green : .secondary)
        }
        Spacer()
        if access != .readable {
          Button("Open Settings") { openSettings() }
        }
      }
    }
    .onAppear { access = MessagesDatabaseAccess.probe() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      access = MessagesDatabaseAccess.probe()
    }
  }

  static func status(_ access: MessagesDatabaseAccess) -> String {
    switch access {
    case .readable: L10n.tr("Allowed")
    case .denied: L10n.tr("Not allowed")
    case .missing: L10n.tr("Messages database not found")
    }
  }

  private func openSettings() {
    NSWorkspace.shared.open(PermissionKind.fullDiskAccess.settingsURL)
  }
}
