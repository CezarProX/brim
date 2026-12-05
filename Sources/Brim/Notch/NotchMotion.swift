import SwiftUI

/// Interruptible springs for the island's outline. Set on the real screen: the reference-fitted open
/// and close (docs/ISLAND-MOTION-REFERENCE.md) read as instant there. The content does not ride these;
/// it fades on its own clock (`IslandTimeline`).
enum NotchMotion {
    /// A spring in `response` / `dampingFraction` terms.
    struct Spring: Equatable {
        var response: Double
        var damping: Double

        /// Open: 90% of the way in ~0.28 s, a ~1% overshoot, landed by ~0.4 s. The reference's own
        /// fit (0.38 / 0.77, 90% in 0.17 s) read as instant on the real screen with Brim's content.
        static let measuredOpen = Spring(response: 0.55, damping: 0.82)
        /// Close: one retract straight to the compact island, 90% in ~0.27 s, no visible undershoot.
        static let retract = Spring(response: 0.48, damping: 0.92)

        /// Layout changes inside the open island, page changes included: no visible bounce in size.
        static let pageResize = Spring(response: 0.5, damping: 0.88)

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
