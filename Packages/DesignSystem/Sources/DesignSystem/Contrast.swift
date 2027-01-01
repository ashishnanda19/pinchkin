import SwiftUI

/// How faint text and lines may be. With Increase Contrast they come much closer to full strength.
public enum Emphasis {
    public static func text(_ opacity: Double, isIncreased: Bool) -> Double { isIncreased ? 1 - (1 - opacity) * 0.2 : opacity }
    /// Borders, tracks and fields that mark where a control is.
    public static func line(_ opacity: Double, isIncreased: Bool) -> Double { isIncreased ? max(opacity, 0.6) : opacity }
}

extension EnvironmentValues {
    /// Increase Contrast is on. Set once at the top of the panel, so the probes can show this look without changing the Mac's settings.
    @Entry public var hasMoreContrast = false
}

extension View {
    /// Text and symbols that step back behind the main text.
    public func ink(_ opacity: Double) -> some View { modifier(Ink(opacity: opacity)) }
}

private struct Ink: ViewModifier {
    let opacity: Double
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    func body(content: Content) -> some View {
        content.foregroundStyle(Palette.text.color.opacity(Emphasis.text(opacity, isIncreased: hasMoreContrast)))
    }
}
