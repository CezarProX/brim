import AppKit

/// Where an agent's mark is drawn from. Nothing is copied into Brim: images are read at runtime from what the
/// agent itself installed on this Mac, and Brim's own vector drawing stands in when there is nothing.
enum AgentMarkSource: Equatable {
  /// Clawd, from the Claude Code editor extension (`ClaudeArt`).
  case claudeArt(URL)
  /// An image the agent's own app ships for itself inside its bundle (the Codex mark in the Codex app).
  case bundledImage(URL)
  /// The installed app's own icon, read through NSWorkspace.
  case appIcon(URL)
  /// Brim's own drawing of the product's mark (`AgentVectorMark`).
  case vector

  /// App artwork already carries its own tile, so it is shown without Brim's plate behind it.
  var isAppArtwork: Bool {
    switch self {
    case .bundledImage, .appIcon: true
    case .claudeArt, .vector: false
    }
  }
}

/// The file-system questions the resolver asks, replaced in tests.
struct AgentMarkLookup {
  var clawd: () -> URL?
  var appURL: (String) -> URL?
  var fileExists: (URL) -> Bool

  static let live = AgentMarkLookup(
    clawd: { ClaudeArt.resource(named: "clawd.svg", in: ClaudeArt.extensionRoots) },
    appURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
    fileExists: { FileManager.default.isReadableFile(atPath: $0.path) })
}

enum AgentMarkResolver {
  /// The Codex app names its own mark this way; light first, since it reads best on the black island.
  static let codexImages = ["icon-codex-light.png", "icon-codex-dark-color.png"]

  static func resolve(_ tool: CodingAgentSession.Tool, lookup: AgentMarkLookup) -> AgentMarkSource {
    switch tool {
    case .claude:
      // Always the mascot: Claude.app's icon is the starburst the hub is moving away from.
      return lookup.clawd().map(AgentMarkSource.claudeArt) ?? .vector
    case .codex:
      guard let app = installedApp(tool, lookup) else { return .vector }
      let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
      if let image = codexImages.lazy.map({ resources.appendingPathComponent($0) }).first(where: lookup.fileExists) {
        return .bundledImage(image)
      }
      // A Codex-named app's icon is the Codex mark; under another name (ChatGPT) it is not.
      return app.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains("codex") ? .appIcon(app) : .vector
    case .cursor, .openCode, .antigravity:
      return installedApp(tool, lookup).map(AgentMarkSource.appIcon) ?? .vector
    }
  }

  private static func installedApp(_ tool: CodingAgentSession.Tool, _ lookup: AgentMarkLookup) -> URL? {
    AgentBrand.bundleIDs(tool).lazy.compactMap(lookup.appURL).first
  }
}

/// Resolved marks and their images, looked up once per launch.
@MainActor
enum AgentMarkImages {
  private static var cache: [CodingAgentSession.Tool: (source: AgentMarkSource, image: NSImage?)] = [:]

  static func source(for tool: CodingAgentSession.Tool) -> AgentMarkSource { entry(tool).source }
  static func image(for tool: CodingAgentSession.Tool) -> NSImage? { entry(tool).image }

  private static func entry(_ tool: CodingAgentSession.Tool) -> (source: AgentMarkSource, image: NSImage?) {
    if let hit = cache[tool] { return hit }
    let source = AgentMarkResolver.resolve(tool, lookup: .live)
    let image: NSImage? =
      switch source {
      case .claudeArt(let url), .bundledImage(let url): NSImage(contentsOf: url)
      case .appIcon(let app): NSWorkspace.shared.icon(forFile: app.path)
      case .vector: nil
      }
    // An unreadable file falls back to the drawing rather than to nothing.
    let entry = image == nil ? (AgentMarkSource.vector, nil) : (source, image)
    cache[tool] = entry
    return entry
  }
}
