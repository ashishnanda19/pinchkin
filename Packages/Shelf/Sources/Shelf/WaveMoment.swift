import Foundation

/// How the wave of light looks at one moment. Lengths are parts of the width of the screen, counted from the edge where it begins.
/// First light gathers at the edge, and a wide rainbow draws in towards it. Then a white bubble bursts out of the edge,
/// pushes the rainbow before it, slows down, and thins until the screen is as before.
struct WaveMoment: Equatable {
    static let burst = 0.72, length = 2.3

    /// The light at the edge.
    var glow: Double
    /// The middle of the rainbow, and how strong it is.
    var rainbow: Double, colour: Double
    /// How far the bubble has come. Below 0 it is still outside.
    var front: Double
    /// How thick the white inside the bubble is, and how bright its rim.
    var milk: Double, rim: Double
    /// How much the rest of the screen dims and blurs.
    var haze: Double

    init(at time: Double) {
        let after = time - Self.burst
        glow = Self.step(0, 0.62, time) * (1 - Self.step(0.05, 0.55, after))
        front = after < 0 ? -0.1 : 0.64 * (1 - exp(-5.2 * after)) + 0.14 * after - 0.02
        // Drawn in from the other side, and pushed back out by the bubble. Both together without a jolt.
        let drawn = 1.25 - 0.95 * Self.step(0, 0.86, time), pushed = front + 0.27
        rainbow = after < -0.1 ? drawn : Self.larger(drawn, pushed, soft: 0.06)
        colour = Self.step(0, 0.35, time) * (1 - Self.step(0.3, 1.25, after))
        milk = after < 0 ? 0 : 0.96 * (1 - 0.45 * Self.step(0.12, 0.42, after)) * (1 - Self.step(0.26, 1.05, after))
        rim = after < 0 ? 0 : 1 - Self.step(0.2, 1.2, after)
        haze = Self.step(0.12, 0.72, time) * (1 - Self.step(0.1, 1, after))
    }

    private static func step(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let part = min(max((value - from) / (to - from), 0), 1)
        return part * part * (3 - 2 * part)
    }

    /// The larger of two numbers, with a rounded corner where they cross.
    private static func larger(_ a: Double, _ b: Double, soft: Double) -> Double { (a + b + ((a - b) * (a - b) + soft * soft).squareRoot()) / 2 }
}
