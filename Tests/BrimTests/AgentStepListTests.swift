import Foundation
import Testing

@testable import Brim

/// The hub's step list and file card, derived from a parsed session.
struct AgentStepListTests {
  private func session(_ state: CodingAgentSession.State, steps: [String], file: String? = nil) -> CodingAgentSession {
    var session = CodingAgentSession(
      tool: .claude, model: "Opus 5.5", state: state, steps: steps, lastMessage: nil, outputTokens: 0, contextTokens: 0,
      turns: 1, started: nil, updated: .now, id: "/tmp/s.jsonl", currentFile: file)
    session.linesAdded = 40
    session.linesRemoved = 9
    return session
  }

  private let newestFirst = ["Running swift build", "Writing Page.swift", "Editing Hero.swift", "Reading Notes.md"]

  @Test func stepsReadAsCommands() {
    let cases: [(String, String)] = [
      ("Reading Notes.md", "Read Notes.md"), ("Editing Hero.swift", "Edit Hero.swift"), ("Writing Page.swift", "Write Page.swift"),
      ("Running swift build", "Run swift build"), ("Running Read the config", "Read the config"), ("Searching TODO", "Search TODO"),
      ("Finding files", "Find files"), ("Browsing the web", "Browse the web"), ("Delegating to an agent", "Delegate to an agent"),
      ("Using apply_patch", "Use apply_patch"), ("Running shell", "Run shell"), ("TodoWrite", "TodoWrite"),
    ]
    for (step, expected) in cases { #expect(AgentStepList.imperative(step) == expected, "\(step)") }
  }

  @Test func runningSessionChecksEarlierStepsAndPointsAtTheLast() {
    let steps = AgentStepList.steps(for: session(.running("Running swift build"), steps: newestFirst))
    #expect(steps.map(\.title) == ["Read Notes.md", "Edit Hero.swift", "Write Page.swift", "Run swift build"])
    #expect(steps.map(\.mark) == [.done, .done, .done, .current])
  }

  @Test func finishedOrThinkingSessionChecksEveryStep() {
    for state in [CodingAgentSession.State.waiting, .done, .thinking] {
      let steps = AgentStepList.steps(for: session(state, steps: newestFirst))
      #expect(steps.allSatisfy { $0.mark == .done }, "\(state)")
    }
  }

  @Test func blockedSessionMarksTheStepItWaitsOn() {
    let steps = AgentStepList.steps(for: session(.needsInput("Approve: Editing Hero.swift"), steps: ["Editing Hero.swift", "Reading Notes.md"]))
    #expect(steps.map(\.mark) == [.done, .blocked])
  }

  @Test func onlyTheNewestStepsAreKeptInOrder() {
    let steps = AgentStepList.steps(for: session(.running("Running swift build"), steps: newestFirst), limit: 2)
    #expect(steps.map(\.title) == ["Write Page.swift", "Run swift build"])
  }

  @Test func noStepsNoList() {
    #expect(AgentStepList.steps(for: session(.thinking, steps: [])).isEmpty)
  }

  // MARK: File card

  @Test func writingAFileShowsItsOwnLineCounts() {
    var live = session(.running("Editing Hero.swift"), steps: ["Editing Hero.swift"], file: "Hero.swift")
    live.fileLinesAdded = 21
    live.fileLinesRemoved = 5
    #expect(AgentFileCard(session: live) == .writing(file: "Hero.swift", added: 21, removed: 5))
  }

  @Test func countsOfAnotherFileAreNotShownAsThisOnes() {
    var live = session(.running("Writing Page.swift"), steps: ["Writing Page.swift"], file: "Hero.swift")
    live.fileLinesAdded = 21
    #expect(AgentFileCard(session: live) == .writing(file: "Page.swift", added: nil, removed: nil))
  }

  @Test func aCommandShowsWhatRuns() {
    #expect(AgentFileCard(session: session(.running("Running swift build"), steps: ["Running swift build"])) == .running(command: "swift build"))
    #expect(AgentFileCard(session: session(.running("Running Read the config"), steps: [])) == .running(command: "Read the config"))
  }

  @Test func finishedSessionSaysDone() {
    #expect(AgentFileCard(session: session(.waiting, steps: newestFirst)) == .done)
    #expect(AgentFileCard(session: session(.done, steps: newestFirst)) == .done)
  }

  @Test func thinkingShowsTheLastFileTouchedOrNothing() {
    var thinking = session(.thinking, steps: newestFirst, file: "Page.swift")
    thinking.fileLinesAdded = 31
    thinking.fileLinesRemoved = 0
    #expect(AgentFileCard(session: thinking) == .saved(file: "Page.swift", added: 31, removed: 0))
    #expect(AgentFileCard(session: session(.thinking, steps: [])) == nil)
    #expect(AgentFileCard(session: session(.running("Reading Notes.md"), steps: [])) == nil)
  }

  @Test func blockedSessionShowsTheAttentionCard() {
    #expect(AgentFileCard(session: session(.needsInput("Approve a command"), steps: [])) == .attention(what: "Approve a command"))
  }

  // MARK: Per-file line counts from the transcript

  @Test func parserKeepsLineCountsPerFile() throws {
    func edit(_ path: String, _ old: String, _ new: String, id: String) -> Data {
      try! JSONSerialization.data(withJSONObject: [
        "type": "assistant", "timestamp": "2026-12-03T10:00:00.000Z",
        "message": ["id": id, "role": "assistant", "content": [[
          "type": "tool_use", "name": "Edit", "input": ["file_path": path, "old_string": old, "new_string": new],
        ]]],
      ])
    }
    func result() -> Data {
      try! JSONSerialization.data(withJSONObject: [
        "type": "user", "timestamp": "2026-12-03T10:00:01.000Z",
        "message": ["role": "user", "content": [["type": "tool_result", "content": "ok"]]],
      ])
    }
    let lines = [
      edit("/p/Hero.swift", "a", "a\nb\nc", id: "1"), result(),
      edit("/p/Page.swift", "x", "x\ny", id: "2"), result(),
      edit("/p/Hero.swift", "a\nb", "z", id: "3"),
    ]
    let parsed = try #require(CodingAgentParser.claude(lines: lines, modified: .now))
    #expect(parsed.currentFile == "Hero.swift")
    #expect(parsed.fileLinesAdded + parsed.fileLinesRemoved > 0)
    // Page.swift's lines are not counted as Hero.swift's.
    let pageOnly = try #require(CodingAgentParser.claude(lines: Array(lines.prefix(4)), modified: .now))
    #expect(pageOnly.currentFile == "Page.swift")
    #expect(parsed.fileLinesAdded + pageOnly.fileLinesAdded == parsed.linesAdded)
    #expect(parsed.fileLinesRemoved + pageOnly.fileLinesRemoved == parsed.linesRemoved)
  }
}
