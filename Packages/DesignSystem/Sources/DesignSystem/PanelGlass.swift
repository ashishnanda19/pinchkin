import SwiftUI

/// The material of the expanded panel: Liquid Glass under a black gradient, with a light rim.
/// Idle and peek stay pure black.
public enum PanelGlass {
    /// Strength of the glass layer. Below 1, some of the sharp background shows through its blur.
    public static let glassOpacity = 0.75

    // Opacity of the black overlay, from top to bottom. It is solid down to the lower edge of the notch.
    public static let shadeBelowNotch = 0.80
    public static let shadeMiddle = 0.52
    public static let shadeBottom = 0.10
    /// Behind the tools, which have small text everywhere and no panes of their own.
    public static let deepMiddle = 0.68, deepBottom = 0.58
    /// Distance over which the solid black eases to `shadeBelowNotch`, in points.
    public static let shadeEase: CGFloat = 17

    // Light rim on the sides and the bottom corners. There is none beside or above the notch.
    // Only a hint of light, because bright edges were too loud.
    public static let rimWidth: CGFloat = 1
    public static let rimSide = 0.08
    public static let rimBottom = 0.20
    /// The same with Increase Contrast.
    public static let clearRimSide = 0.30, clearRimBottom = 0.75
    /// A wider, blurred line inside the edge that softens the rim, relative to the rim's own opacity.
    public static let rimGlow = 0.35
    public static let rimGlowWidth: CGFloat = 5
    public static let rimGlowBlur: CGFloat = 3

    // The bending glass, used instead of Apple's when the user allows Screen Recording. Lengths are points.
    /// Width of the curved zone along the sides and the bottom.
    public static let lensRim: CGFloat = 30
    /// How far inside the panel the outermost edge fetches its picture from.
    public static let lensPull: CGFloat = 58
    /// Difference in bending between red, green and blue. Makes the coloured fringes.
    public static let lensSplit = 0.15
    /// Softness of the picture in the flat middle. It doubles towards the edge.
    public static let lensScatter: CGFloat = 1.7
    /// Extra light caught by the curved zone.
    public static let lensGlow = 0.35
    /// Below 1, a white window behind the panel stays darker than the text on it.
    public static let lensBrightness = 0.85

    // Soft black behind text and controls only, so the rest of the panel can stay clear.
    public static let textShade = 0.45
    /// The light passes behind these two rows, so they need more.
    public static let progressShade = 0.68
    public static let controlShade = 0.55
    /// Small labels in the lower part of the calendar and files tabs, where the glass is clearest.
    public static let labelShade = 0.85
    public static let localShadeBlur: CGFloat = 14

    /// Opacity of the black overlay at a distance from the top of the panel.
    /// The curve has no corners, because the eye sees a corner in a gradient as a band.
    public static func shade(at y: CGFloat, notch: CGFloat, height: CGFloat, isDeep: Bool = false) -> Double {
        let points: [(y: CGFloat, value: Double)] = [
            (notch, 1), (notch + shadeEase, shadeBelowNotch), (height / 2, isDeep ? deepMiddle : shadeMiddle), (height, isDeep ? deepBottom : shadeBottom),
        ]
        guard y > points[0].y else { return 1 }
        guard let next = points.firstIndex(where: { $0.y >= y }), next > 0 else { return points[3].value }
        func secant(_ i: Int) -> Double { (points[i + 1].value - points[i].value) / Double(points[i + 1].y - points[i].y) }
        // Monotone cubic: level at the notch, and never above or below the points it joins.
        func slope(_ i: Int) -> Double {
            if i == 0 { return 0 }
            if i == points.count - 1 { return secant(i - 1) }
            let (a, b) = (secant(i - 1), secant(i))
            return a * b > 0 ? 2 * a * b / (a + b) : 0
        }
        let (a, b) = (points[next - 1], points[next])
        let span = Double(b.y - a.y), t = Double(y - a.y) / span
        return a.value * (1 + 2 * t) * (1 - t) * (1 - t) + slope(next - 1) * span * t * (1 - t) * (1 - t)
            + b.value * t * t * (3 - 2 * t) + slope(next) * span * t * t * (t - 1)
    }

    /// The overlay as gradient stops over the full height of the open panel.
    public static func shadeStops(notch: CGFloat, height: CGFloat, isGlass: Bool, isDeep: Bool = false) -> [Gradient.Stop] {
        (0...shadeSteps).map { step in
            let location = CGFloat(step) / CGFloat(shadeSteps)
            let opacity = isGlass ? shade(at: location * height, notch: notch, height: height, isDeep: isDeep) : 1
            return .init(color: Palette.notch.color.opacity(opacity), location: location)
        }
    }

    private static let shadeSteps = 48
}

extension View {
    /// Soft black behind this view only. Does not change its layout.
    public func localShade(_ opacity: Double, reach: CGFloat = 5) -> some View {
        background {
            Capsule()
                .fill(Palette.notch.color.opacity(opacity))
                .padding(-reach)
                .blur(radius: PanelGlass.localShadeBlur)
                .allowsHitTesting(false)
        }
    }
}
