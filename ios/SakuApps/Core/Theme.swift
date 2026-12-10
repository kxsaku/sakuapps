import SwiftUI

// One colour system for every app. Values are OKLCH, converted once to sRGB hex
// (tools/palette.py). Rule: every colour has exactly one job.
//
//   Surfaces   depth by lightness only, one cool neutral hue (265). No shadows, no glow.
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

// Motion: one curve for everything that moves in response to a tap. No overshoot, no idle animation.
enum Motion {
    static let quick = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.18)
    static let standard = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.28)
    static let sheet = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.36)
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
