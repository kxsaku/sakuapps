import SwiftUI

// One colour system for every app. Values are OKLCH, converted once to sRGB hex
// (tools/palette.py). Rule: every colour has exactly one job.
//
//   Surfaces   depth by lightness only, one cool neutral hue (265). No drop shadows; the only glow is
//              an app's own accent, and only on the home screen.
//   Text       primary / secondary / tertiary.
//   Status     ok = done, warn = needs attention, bad = failed or destructive, info = neutral fact.
//   Accent     the current app's own hue; used only for "you can act here" and "selected".
enum Palette {
    static let bg = Color(hex: 0x0A0C11)
    static let surface1 = Color(hex: 0x12151A)
    static let surface2 = Color(hex: 0x1B1D23)
    static let surface3 = Color(hex: 0x24272D)
    static let line = Color(hex: 0x2B2E34)
    static let lineStrong = Color(hex: 0x3F424A)

    static let text = Color(hex: 0xEFF0F3)
    static let text2 = Color(hex: 0xAFB3BB)
    static let text3 = Color(hex: 0x7C8089)

    static let ok = Color(hex: 0x61CA8B)
    static let warn = Color(hex: 0xEDB65C)
    static let bad = Color(hex: 0xED6863)
    static let info = Color(hex: 0x79B1E0)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// The accent of the app currently on screen, passed down the view tree.
private struct AccentKey: EnvironmentKey { static let defaultValue = Color(hex: 0x75C0F4) }
extension EnvironmentValues {
    var appAccent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 18
}

// Motion: one family of critically-damped (or nearly) springs for everything that moves.
// Springs, not timing curves: they retarget mid-flight and keep their velocity, so a second tap never
// makes anything jump. Durations are perceptual (spring(duration:bounce:), WWDC23 "Animate with springs").
// Rules: no idle animation; secondary content fades, primary content moves; under Reduce Motion movement
// becomes a short dissolve (Motion.fade).
enum Motion {
    // App-wide tokens (used by every app; kept source-compatible).
    static let quick = Animation.spring(duration: 0.2, bounce: 0)
    static let standard = Animation.spring(duration: 0.3, bounce: 0)
    static let sheet = Animation.spring(duration: 0.38, bounce: 0)

    /// Home screen: layout morph, reorder, the layout switcher pill, deck taps. One spring for all of it.
    static let home = Animation.spring(duration: 0.44, bounce: 0.12)
    /// Opening an app from its tile, and closing it back onto the tile.
    static let open = Animation.spring(duration: 0.42, bounce: 0)
    static let close = Animation.spring(duration: 0.38, bounce: 0)
    /// The lock screen handing over to the home screen.
    static let reveal = Animation.spring(duration: 0.55, bounce: 0)
    /// Press feedback: in fast, out with a little life.
    static let pressDown = Animation.spring(duration: 0.16, bounce: 0)
    static let pressUp = Animation.spring(duration: 0.34, bounce: 0.22)
    /// Reduce Motion replacement for anything that would travel.
    static let fade = Animation.easeOut(duration: 0.2)

    /// Spring that continues a finger's velocity into the settle (deck paging). `velocity` is in
    /// "fractions of the remaining distance per second", as interpolatingSpring expects.
    static func settle(velocity: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: 240, damping: 30, initialVelocity: velocity)
    }

    static func motion(_ a: Animation, reduced: Bool) -> Animation { reduced ? fade : a }
}

// Typography: San Francisco throughout; hierarchy from size and weight, numbers always tabular.
enum Type_ {
    static let display = Font.system(size: 30, weight: .bold)
    static let title = Font.system(size: 22, weight: .semibold)
    static let headline = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 16)
    static let callout = Font.system(size: 15)
    static let caption = Font.system(size: 13)
    static let micro = Font.system(size: 11, weight: .semibold)
    static let label = Font.system(size: 12, weight: .semibold)
}
