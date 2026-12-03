import Foundation

/// Lines added and removed per file over a session, so the file card shows its own file's counts.
struct FileLineCounts {
  private var counts: [String: (added: Int, removed: Int)] = [:]
  private var latestKey: String?

  mutating func add(_ added: Int, _ removed: Int, to path: String) {
    let current = counts[path] ?? (0, 0)
    counts[path] = (current.added + added, current.removed + removed)
    latestKey = path
  }

  /// The last change could not be attributed to one file.
  mutating func forgetLatest() { latestKey = nil }

  /// Counts for the file changed last.
  var latest: (Int, Int) {
    guard let latestKey, let entry = counts[latestKey] else { return (0, 0) }
    return (entry.added, entry.removed)
  }
}

/// One row of the hub's step list.
struct AgentStep: Equatable {
  enum Mark: Equatable {
    /// Finished: a check.
    case done
    /// Running now: an arrow.
    case current
    /// The agent waits on the user for this one.
    case blocked
  }

  let title: String
  let mark: Mark
}

/// The step list, oldest first, written as commands ("Read Notes.md") the way a to-do list reads.
enum AgentStepList {
  /// Parser gerunds to commands. The parser's strings stay as they are; other code matches on them.
  private static let verbs: [(gerund: String, command: String)] = [
    ("Reading", "Read"), ("Editing", "Edit"), ("Writing", "Write"), ("Searching", "Search"), ("Using", "Use"), ("Running", "Run"),
  ]
  private static let whole: [String: String] = [
    "Finding files": "Find files", "Browsing the web": "Browse the web", "Delegating to an agent": "Delegate to an agent",
  ]

  /// "Reading Notes.md" → "Read Notes.md". A shell step carrying the agent's own sentence ("Running Read the
  /// config") is that sentence.
  static func imperative(_ step: String) -> String {
    let (format, argument) = parts(step)
    return argument.map { format.replacingOccurrences(of: "%@", with: $0) } ?? format
  }

  /// `imperative` in the app's language; the file name or command is kept as it is.
  static func localized(_ step: String) -> String {
    let (format, argument) = parts(step)
    return argument.map { L10n.tr(format, $0) } ?? L10n.tr(format)
  }

  private static func parts(_ step: String) -> (format: String, argument: String?) {
    if let command = whole[step] { return (command, nil) }
    for verb in verbs where step.hasPrefix(verb.gerund + " ") {
      let rest = String(step.dropFirst(verb.gerund.count + 1))
      if verb.gerund == "Running", rest.first?.isUppercase == true { return ("%@", rest) }
      return (verb.command + " %@", rest)
    }
    return ("%@", step)
  }

  /// The newest `limit` steps in the order they happened. While a tool runs its step is current; while the
  /// agent waits on the user that step is blocked; otherwise every step is done.
  static func steps(for session: CodingAgentSession, limit: Int = 4) -> [AgentStep] {
    let recent = Array(session.steps.prefix(limit).reversed())
    let lastMark: AgentStep.Mark
    switch session.state {
    case .running: lastMark = .current
    case .needsInput: lastMark = .blocked
    case .thinking, .waiting, .done: lastMark = .done
    }
    return recent.enumerated().map { index, step in
      AgentStep(title: imperative(step), mark: index == recent.count - 1 ? lastMark : .done)
    }
  }
}

/// The card on the right of the step list: the file being written, the command running, or "Done".
enum AgentFileCard: Equatable {
  /// An edit is in flight. Counts are nil when they belong to another file.
  case writing(file: String, added: Int?, removed: Int?)
  case running(command: String)
  /// Between tools: the file touched last and its counts.
  case saved(file: String, added: Int, removed: Int)
  case attention(what: String)
  case done

  init?(session: CodingAgentSession) {
    switch session.state {
    case .needsInput(let what):
      self = .attention(what: what)
    case .waiting, .done:
      self = .done
    case .running(let step):
      if let file = Self.file(in: step) {
        let own = file == session.currentFile
        self = .writing(file: file, added: own ? session.fileLinesAdded : nil, removed: own ? session.fileLinesRemoved : nil)
      } else if step.hasPrefix("Running ") {
        self = .running(command: String(step.dropFirst("Running ".count)))
      } else {
        return nil
      }
    case .thinking:
      guard let file = session.currentFile else { return nil }
      self = .saved(file: file, added: session.fileLinesAdded, removed: session.fileLinesRemoved)
    }
  }

  /// The file an edit step writes: "Editing Hero.swift" → "Hero.swift".
  private static func file(in step: String) -> String? {
    for prefix in ["Editing ", "Writing "] where step.hasPrefix(prefix) {
      let file = String(step.dropFirst(prefix.count))
      return file == "a file" ? nil : file
    }
    return nil
  }
}
