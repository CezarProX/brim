import Foundation

/// A damped spring carrying a transition's progress from 0 to 1, solved in closed form so any
/// moment's value and velocity are exact: the same curve as SwiftUI's
/// `spring(response:dampingFraction:)` (stiffness (2π / response)², unit mass), plus an initial
/// velocity so a transition retargeted mid-flight keeps moving at the speed it had.
struct IslandSpringMotion: Equatable {
  var response: Double
  var damping: Double
  /// Progress per second at t = 0.
  var initialVelocity: Double = 0

  private var omega: Double { 2 * Double.pi / max(0.01, response) }

  /// Progress at `t` seconds: 0 at the start, 1 at rest (it may overshoot).
  func value(_ t: Double) -> Double {
    guard t > 0 else { return 0 }
    return 1 + displacement(t).0
  }

  /// Progress per second at `t`.
  func velocity(_ t: Double) -> Double {
    guard t > 0 else { return initialVelocity }
    return displacement(t).1
  }

  /// At rest: within 0.1% of the target and nearly still.
  func isSettled(_ t: Double) -> Bool {
    t > 0 && abs(value(t) - 1) < 0.001 && abs(velocity(t)) < 0.02
  }

  /// Displacement from the target (starting at -1) and its velocity.
  private func displacement(_ t: Double) -> (Double, Double) {
    let w = omega
    let z = max(0, damping)
    let v0 = initialVelocity
    if z < 0.999 {
      let wd = w * (1 - z * z).squareRoot()
      let c1 = -1.0
      let c2 = (v0 + z * w * c1) / wd
      let decay = exp(-z * w * t)
      let cosT = cos(wd * t), sinT = sin(wd * t)
      let y = decay * (c1 * cosT + c2 * sinT)
      let dy = decay * ((-z * w) * (c1 * cosT + c2 * sinT) + (-c1 * wd * sinT + c2 * wd * cosT))
      return (y, dy)
    }
    if z <= 1.001 {
      let c1 = -1.0
      let c2 = v0 + w * c1
      let decay = exp(-w * t)
      let y = (c1 + c2 * t) * decay
      let dy = (c2 - w * (c1 + c2 * t)) * decay
      return (y, dy)
    }
    let root = w * (z * z - 1).squareRoot()
    let r1 = -z * w + root, r2 = -z * w - root
    // y = a e^{r1 t} + b e^{r2 t}, y(0) = -1, y'(0) = v0.
    let b = (v0 + r1) / (r2 - r1) * 1
    let a = -1 - b
    let e1 = exp(r1 * t), e2 = exp(r2 * t)
    return (a * e1 + b * e2, a * r1 * e1 + b * r2 * e2)
  }
}
