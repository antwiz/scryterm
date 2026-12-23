import AppKit
import SwiftUI
import TTYTheme

/// The few colours onboarding is drawn in, taken from the theme on screen:
/// choosing a theme restyles the window that is asking.
struct OnboardingLook: Equatable {
    var page: ThemeColor
    var ink: ThemeColor
    var accent: ThemeColor
    /// Text on the accent, for the button that carries it.
    var onAccent: ThemeColor
    /// The state marks' colours, the same as the tab bar's.
    var waiting: ThemeColor
    var finished: ThemeColor
    var failed: ThemeColor
    var isDark: Bool

    init(_ theme: ResolvedTheme) {
        func slot(_ index: Int) -> ThemeColor {
            theme.ansi.indices.contains(index) ? theme.ansi[index] : theme.foreground
        }
        page = theme.background
        ink = theme.foreground
        isDark = theme.page == .dark
        // A theme's accent only has to read as a cursor. Here it fills a
        // button and draws small marks, so it moves toward the text's colour
        // until it stands off the page.
        let base = (theme.cursor ?? theme.focusBorderColor ?? slot(12)).standing(off: page, by: 3, toward: ink)
        let white = ThemeColor(red: 255, green: 255, blue: 255)
        let black = ThemeColor(red: 16, green: 14, blue: 22)
        onAccent = base.contrast(with: white) >= base.contrast(with: black) ? white : black
        // A middling accent is a little short of legible under either.
        accent = base.standing(off: onAccent, by: 4.5, toward: onAccent == white ? black : white)
        waiting = (theme.tabs.badges.attention.color ?? slot(3)).standing(off: page, by: 2, toward: ink)
        finished = (theme.tabs.badges.finished.color ?? slot(2)).standing(off: page, by: 2, toward: ink)
        failed = slot(9).standing(off: page, by: 2, toward: ink)
    }
}

extension ThemeColor {
    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: ThemeColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(with other: ThemeColor, _ fraction: Double) -> ThemeColor {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8((Double(a) + (Double(b) - Double(a)) * min(max(fraction, 0), 1)).rounded())
        }
        return ThemeColor(red: mix(red, other.red), green: mix(green, other.green), blue: mix(blue, other.blue))
    }

    /// This colour, moved toward `other` in steps until its contrast with
    /// `page` reaches `ratio`.
    func standing(off page: ThemeColor, by ratio: Double, toward other: ThemeColor) -> ThemeColor {
        for step in 0...10 {
            let colour = mixed(with: other, Double(step) / 10)
            if colour.contrast(with: page) >= ratio { return colour }
        }
        return other
    }

    var swiftUI: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }

    var appKit: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}
