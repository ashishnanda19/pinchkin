import SwiftUI

public struct MotionToken: Equatable, Sendable {
    public let response: Double
    public let damping: Double

    public var animation: Animation { .spring(response: response, dampingFraction: damping) }
}

public enum Motion {
    public static let snappy = MotionToken(response: 0.30, damping: 0.80)
    public static let morph = MotionToken(response: 0.45, damping: 0.75)
    /// For closing onto the hardware notch. Fully damped: a bounce would uncover the notch's lower edge.
    public static let settle = MotionToken(response: 0.36, damping: 1)
    /// Something is put down and settles: visibly springy.
    public static let land = MotionToken(response: 0.42, damping: 0.62)
    public static let lyric = MotionToken(response: 0.55, damping: 0.68)

    /// Text appears once there is room for it, and is gone before the closing edge reaches it.
    public static let contentIn = Animation.easeOut(duration: 0.22).delay(0.08)
    public static let contentOut = Animation.easeOut(duration: 0.1)

    /// Used instead of any spring when Reduce Motion is on.
    public static let crossFade = Animation.easeInOut(duration: 0.2)
}
