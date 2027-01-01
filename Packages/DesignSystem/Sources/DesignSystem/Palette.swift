import SwiftUI

/// An sRGB colour that can be drawn and measured.
public struct RGB: Equatable, Sendable {
    public let red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    public init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// WCAG 2 relative luminance.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio, from 1 to 21.
    public func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The signature palette, "Dusk", as colour roles.
public enum Palette {
    public static let primary = RGB(hex: 0x8B83E6)
    public static let warm = RGB(hex: 0xF4B393)
    /// Plain blue for selection, drop targets and main buttons. Light text can be read on it.
    public static let signal = RGB(hex: 0x0A66DB)
    /// The same for thin lines on dark ground.
    public static let signalLight = RGB(hex: 0x4AA3FF)
    /// The current time and the weekday, as in the Calendar app.
    public static let today = RGB(hex: 0xFF5A50)
    public static let surface = RGB(hex: 0x17141F)
    public static let text = RGB(hex: 0xF6F2EE)
    /// Pure black, so the panel merges with the hardware notch.
    public static let notch = RGB(hex: 0x000000)
}
