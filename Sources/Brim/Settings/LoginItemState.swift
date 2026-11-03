// LoginItemState.swift
// Brim
//
// How the "Launch at login" toggles read `SMAppService`. Kept pure so the decisions are testable.

import ServiceManagement

enum LoginItemState {
  /// What the toggle shows. A registration still waiting for approval in Login Items is on: Brim
  /// is registered, macOS only needs the user to allow it.
  static func isOn(_ status: SMAppService.Status) -> Bool {
    status == .enabled || status == .requiresApproval
  }

  /// Only a real difference reaches `SMAppService`, so reflecting the system state in the toggle
  /// (on appear, or after a failure) never registers or unregisters anything by itself.
  static func needsChange(to wanted: Bool, from status: SMAppService.Status) -> Bool {
    isOn(status) != wanted
  }

  static func needsApproval(_ status: SMAppService.Status) -> Bool { status == .requiresApproval }
}
