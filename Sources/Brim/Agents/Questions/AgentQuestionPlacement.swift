import CoreGraphics
import Foundation

/// Where the question popup sits. It starts centered under the camera; once dragged it remembers the
/// top-center point, so cards of different heights grow down from the spot the user picked.
enum AgentQuestionPlacement {
  static let gap: CGFloat = 4

  static func frame(size: CGSize, screen: CGRect, safeTop: CGFloat, anchor: CGPoint?) -> CGRect {
    guard let anchor else {
      return CGRect(x: screen.midX - size.width / 2, y: screen.maxY - safeTop - size.height - gap, width: size.width, height: size.height)
    }
    let x = min(max(anchor.x - size.width / 2, screen.minX), max(screen.minX, screen.maxX - size.width))
    let y = min(max(anchor.y - size.height, screen.minY), max(screen.minY, screen.maxY - size.height))
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }

  static func anchor(of frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.maxY) }

  static func encode(_ anchor: CGPoint) -> String { "\(Double(anchor.x)),\(Double(anchor.y))" }

  static func decode(_ text: String?) -> CGPoint? {
    guard let parts = text?.split(separator: ","), parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
    return CGPoint(x: x, y: y)
  }
}

extension AppSettings {
  /// Top-center of the question popup after the user dragged it; nil while it sits under the camera.
  var agentQuestionAnchor: CGPoint? {
    get { AgentQuestionPlacement.decode(defaults.string(forKey: "agents.questions.anchor")) }
    set {
      if let newValue { defaults.set(AgentQuestionPlacement.encode(newValue), forKey: "agents.questions.anchor") } else {
        defaults.removeObject(forKey: "agents.questions.anchor")
      }
    }
  }
}
