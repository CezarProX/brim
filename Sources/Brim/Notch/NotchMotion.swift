import SwiftUI

/// Interruptible springs for the island. The open spring is fitted to the reference films frame by
/// frame (docs/ISLAND-MOTION-REFERENCE.md); the close is set by eye on a real 120 Hz screen, where the
/// fitted close read as instant; the rest are Brim tuning.
enum NotchMotion {
    /// A spring in `response` / `dampingFraction` terms.
    struct Spring: Equatable {
        var response: Double
        var damping: Double

        /// Open: reaches 90% in ~11 frames at 60 Hz, overshoots ~2%, settles by ~23 frames.
        static let measuredOpen = Spring(response: 0.38, damping: 0.77)
        /// Close: one retract straight to the compact island, travel spread so that no 120 Hz frame
        /// moves more than ~10% of it, with a spring-natural undershoot of under 1%.
        static let retract = Spring(response: 0.44, damping: 0.86)

        /// Layout changes inside the open island, page changes included: no visible bounce in size.
        static let pageResize = Spring(response: 0.42, damping: 0.85)

        static var open: Spring { tuned(measuredOpen, key: "Open") }
        static var close: Spring { tuned(retract, key: "Close") }
        static var page: Spring { tuned(pageResize, key: "Page") }

        /// Debug tuning without a rebuild: `defaults write io.github.cezarprox.brim debugCloseResponse
        /// 0.5` (and `debugCloseDamping`, `debugOpenResponse`, `debugOpenDamping`, `debugPageResponse`,
        /// `debugPageDamping`). Read each time a
        /// transition starts; absent or out of range keeps the built-in value.
        static func tuned(_ base: Spring, key: String, defaults: UserDefaults = .standard) -> Spring {
            var spring = base
            if let response = defaults.object(forKey: "debug\(key)Response") as? Double, (0.05...3).contains(response) {
                spring.response = response
            }
            if let damping = defaults.object(forKey: "debug\(key)Damping") as? Double, (0.1...2).contains(damping) {
                spring.damping = damping
            }
            return spring
        }
    }

    /// Scales a spring's duration by the Animation speed preset. Bounce is a ratio, so it stays.
    static func spring(duration: Double, bounce: Double, speed: ShellAnimationSpeed = AppSettings.shared.shellAnimationSpeed) -> Animation {
        .spring(duration: duration * speed.durationScale, bounce: bounce)
    }

    /// Spring in `response`/`dampingFraction` terms, with the speed preset applied (response / speed).
    static func spring(response: Double, damping: Double, speed: ShellAnimationSpeed = AppSettings.shared.shellAnimationSpeed) -> Animation {
        .spring(response: response * speed.durationScale, dampingFraction: damping)
    }

    /// Shell springs (`Spring.open` / `Spring.close`). Content handoffs ride the same transaction
    /// (`IslandMorphTiming`). Reduce Motion swaps both for a 0.3 s critically damped spring.
    static func expansion(_ expanded: Bool, reduceMotion: Bool) -> Animation? {
        if reduceMotion { return .spring(response: 0.3, dampingFraction: 1) }
        let shell = expanded ? Spring.open : Spring.close
        return spring(response: shell.response, damping: shell.damping)
    }

    /// State and layout changes inside the open island, page changes included (`Spring.page`).
    static func layout(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        let page = Spring.page
        return spring(response: page.response, damping: page.damping)
    }

    /// Hover highlights.
    static func feedback(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : spring(duration: 0.2, bounce: 0)
    }

    /// Press-down and release of a control.
    static func press(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : spring(duration: 0.24, bounce: 0.4)
    }
}
