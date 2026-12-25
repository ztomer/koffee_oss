import AppKit
import SwiftUI

/// What the views stand on: the window's own background, and the card on it. Both are the system's and
/// opaque, so nothing behind them, wallpaper or liquid, gets under a word.
enum Ground {
    static let window = NSColor.windowBackgroundColor
    static let card = NSColor.underPageBackgroundColor
}

extension NSWindow {
    /// The one place a window gets its background, the app's and the render harness's alike: a harness with
    /// a ground of its own drew every picture on white while the app stood on the wallpaper (KO.CLEARWINDOW).
    func layGround() {
        isOpaque = true
        backgroundColor = Ground.window
    }
}

/// A colour to write in. The system's orange, green and yellow are made for shapes and are 2 to 1 on a light
/// ground, where words need 4.5; this is the same hue, darker in light and lighter in dark until it has it.
struct Ink: ShapeStyle {
    let color: Color

    /// Over the 4.5 that words need, for the edges of small letters and a tint laid on the card.
    static let contrast: Float = 5.5

    /// The quiet ink of captions and second lines.
    static let quiet = Color.primary.opacity(0.78)

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let ground = Color(nsColor: Ground.card).resolve(in: environment).luminance
        var ink = color.resolve(in: environment)
        let own = ink.luminance
        if environment.colorScheme == .dark {
            let needed = Self.contrast * (ground + 0.05) - 0.05
            let white = own < needed ? (needed - own) / (1 - own) : 0
            ink.linearRed += (1 - ink.linearRed) * white
            ink.linearGreen += (1 - ink.linearGreen) * white
            ink.linearBlue += (1 - ink.linearBlue) * white
        } else {
            let needed = (ground + 0.05) / Self.contrast - 0.05
            let kept = own > needed ? needed / own : 1
            ink.linearRed *= kept
            ink.linearGreen *= kept
            ink.linearBlue *= kept
        }
        return ink
    }
}

extension Color {
    /// This colour as words are written in it.
    var ink: Ink { Ink(color: self) }
}

extension Color.Resolved {
    /// The relative luminance the WCAG contrast is worked out from.
    var luminance: Float { 0.2126 * linearRed + 0.7152 * linearGreen + 0.0722 * linearBlue }
}
