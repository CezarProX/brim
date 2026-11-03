import AppKit
import Foundation

/// Best-effort two-way sync with a "Brim" folder in Apple Notes. Newest edit wins; nothing is deleted.
@MainActor
final class AppleNotesSync: ObservableObject {
  static let shared = AppleNotesSync()
  @Published private(set) var status: String?
  @Published private(set) var syncing = false
  /// Sync is on but Notes is closed, so the automatic sync was skipped; the panel offers "Open Notes".
  @Published private(set) var waitingForNotes = false

  var enabled: Bool { AppSettings.shared.appleNotesSyncEnabled }

  /// `launching` is for an explicit request from the user: it may start Notes. The automatic sync on
  /// panel open never does, since the read script would launch Notes (and create its folder) each time.
  func sync(notes: NotesModel, launching: Bool = false) async {
    guard enabled, !syncing else { return }
    let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Notes").isEmpty
    waitingForNotes = !running && !launching
    guard running || launching else { status = nil; return }
    syncing = true
    defer { syncing = false }
    do {
      let output = try await AppleScriptRunner.run(AppleNotesBridge.readScript, timeout: 20)
      let plan = NotesSyncPlan.make(local: notes.notes, remote: AppleNotesBridge.parse(output))
      try await apply(plan, to: notes)
      status = "Synced with Apple Notes"
    } catch {
      status = "Apple Notes didn’t answer. Allow Brim to control Notes in System Settings → Privacy & Security → Automation."
    }
  }

  private func apply(_ plan: NotesSyncPlan, to notes: NotesModel) async throws {
    for (id, remote) in plan.pullUpdate {
      notes.update(id, text: remote.text, now: remote.modified)
    }
    // New notes from Apple Notes go in last (even if a push fails), in one batch, so a "limit reached"
    // warning isn't cleared by the saves before it.
    let pulled = plan.pullCreate.map { IslandNote(id: UUID(), text: $0.text, edited: $0.modified, appleID: $0.id) }
    defer { if !pulled.isEmpty { notes.merge(pulled) } }
    for id in plan.pushCreate {
      guard let note = notes.notes.first(where: { $0.id == id }) else { continue }
      let appleID = try await AppleScriptRunner.run(AppleNotesBridge.createScript(text: note.text), timeout: 15)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !appleID.isEmpty { notes.setAppleID(appleID, for: id) }
    }
    for id in plan.pushUpdate {
      guard let note = notes.notes.first(where: { $0.id == id }), let appleID = note.appleID,
        let script = AppleNotesBridge.updateScript(id: appleID, text: note.text)
      else { continue }
      _ = try await AppleScriptRunner.run(script, timeout: 15)
    }
  }
}
