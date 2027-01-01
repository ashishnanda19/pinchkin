import SwiftUI

/// A small button that gives way when pressed. Filled for the main action.
public struct PillStyle: ButtonStyle {
    private let fill: Color?
    private let width: CGFloat?
    private let height: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hasMoreContrast) private var hasMoreContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(fill: Color? = nil, width: CGFloat? = nil, height: CGFloat = 24) { (self.fill, self.width, self.height) = (fill, width, height) }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.text.color)
            .lineLimit(1)
            .padding(.horizontal, width == nil ? 10 : 0)
            .frame(width: width, height: height)
            .background(fill ?? Palette.text.color.opacity(hovering ? 0.24 : 0.13), in: .capsule)
            .overlay { Capsule().strokeBorder(Palette.text.color.opacity(hasMoreContrast ? 0.7 : 0), lineWidth: 1) }
            .brightness(fill != nil && hovering ? 0.08 : 0)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .onPointer { hovering = $0 }
            .animation(Motion.snappy.animation, value: configuration.isPressed)
            .animation(Motion.snappy.animation, value: hovering)
    }
}
