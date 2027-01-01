import SwiftUI
import Testing
@testable import DesignSystem

@Test func contrastMatchesKnownValues() {
    #expect(abs(RGB(hex: 0xFFFFFF).contrast(with: RGB(hex: 0x000000)) - 21) < 0.001)
    #expect(RGB(hex: 0x777777).contrast(with: RGB(hex: 0x777777)) == 1)
    #expect(abs(RGB(hex: 0x767676).contrast(with: RGB(hex: 0xFFFFFF)) - 4.54) < 0.01)
}

@Test(arguments: [Palette.primary, Palette.warm, Palette.text], [Palette.notch, Palette.surface])
func foregroundsAreReadableAsSmallText(foreground: RGB, background: RGB) {
    #expect(foreground.contrast(with: background) >= 4.5)
}

@Suite struct PanelGlassTests {
    private func shade(_ y: CGFloat) -> Double { PanelGlass.shade(at: y, notch: 38, height: 144) }

    @Test func shadeMeetsItsTokens() {
        #expect(shade(0) == 1 && shade(38) == 1)
        #expect(abs(shade(38 + PanelGlass.shadeEase) - PanelGlass.shadeBelowNotch) < 1e-9)
        #expect(abs(shade(72) - PanelGlass.shadeMiddle) < 1e-9)
        #expect(abs(shade(144) - PanelGlass.shadeBottom) < 1e-9)
    }

    /// A rise or a jump would show as a band.
    @Test func shadeOnlyFallsAndNeverJumps() {
        let values = stride(from: 0.0, through: 144, by: 0.5).map { shade($0) }
        #expect(zip(values, values.dropFirst()).allSatisfy { $1 <= $0 + 1e-9 && $0 - $1 < 0.02 })
    }

    /// Idle, peek and Reduce Transparency.
    @Test func shadeIsSolidWithoutGlass() {
        let stops = PanelGlass.shadeStops(notch: 38, height: 144, isGlass: false)
        #expect(stops.allSatisfy { $0.color == Palette.notch.color.opacity(1) })
    }
}

@Suite struct ContrastTests {
    /// `front` at an opacity over an opaque colour.
    private func over(_ back: RGB, _ front: RGB, _ opacity: Double) -> RGB {
        func mix(_ a: Double, _ b: Double) -> Double { a * (1 - opacity) + b * opacity }
        return RGB(red: mix(back.red, front.red), green: mix(back.green, front.green), blue: mix(back.blue, front.blue))
    }

    @Test func buttonsAndTheWeekdayAreReadable() {
        #expect(Palette.text.contrast(with: Palette.signal) >= 4.5)
        #expect(Palette.today.contrast(with: Palette.notch) >= 4.5)
        #expect(Palette.signalLight.contrast(with: Palette.notch) >= 3)
    }

    /// 0.6 is the faintest text in the panel.
    @Test func faintTextIsReadableOnTheSolidPanel() {
        #expect(over(Palette.notch, Palette.text, 0.6).contrast(with: Palette.notch) >= 4.5)
    }

    @Test func increaseContrastMakesEverythingStronger() {
        for opacity in [0.1, 0.35, 0.6, 0.7] {
            #expect(Emphasis.text(opacity, isIncreased: false) == opacity && Emphasis.line(opacity, isIncreased: false) == opacity)
            #expect(Emphasis.text(opacity, isIncreased: true) > opacity && Emphasis.line(opacity, isIncreased: true) >= 0.6)
        }
        // The level that WCAG calls enhanced.
        #expect(over(Palette.notch, Palette.text, Emphasis.text(0.6, isIncreased: true)).contrast(with: Palette.notch) >= 7)
        #expect(over(Palette.notch, Palette.text, Emphasis.line(0.1, isIncreased: true)).contrast(with: Palette.notch) >= 3)
    }
}
