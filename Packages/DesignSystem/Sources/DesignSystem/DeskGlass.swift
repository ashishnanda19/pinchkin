import SwiftUI

/// The material of the panel for small windows of their own: black at the top, clearing into Liquid Glass at the bottom, with the same quiet rim.
public struct DeskGlass: ViewModifier {
    private let radius: CGFloat
    /// More black, for windows with much small text.
    private let isDeep: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    public init(radius: CGFloat, isDeep: Bool = false) { (self.radius, self.isDeep) = (radius, isDeep) }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), hasMoreContrast = contrast == .increased, isSolid = reduceTransparency || hasMoreContrast
        content
            .background {
                ZStack {
                    // Behind much small text nothing sharp may show through.
                    if !isSolid { Color.clear.glassEffect(isDeep ? .regular : .clear, in: shape).opacity(isDeep ? 1 : PanelGlass.glassOpacity) }
                    shape.fill(LinearGradient(stops: Self.shade(isSolid: isSolid, isDeep: isDeep), startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(hasMoreContrast ? PanelGlass.clearRimSide : PanelGlass.rimSide), .white.opacity(hasMoreContrast ? PanelGlass.clearRimBottom : PanelGlass.rimBottom)], startPoint: .top, endPoint: .bottom), lineWidth: PanelGlass.rimWidth)
                    .allowsHitTesting(false)
            }
            .foregroundStyle(Palette.text.color)
            .environment(\.colorScheme, .dark)
            .environment(\.hasMoreContrast, hasMoreContrast)
    }

    /// Eased, so that no band can be seen.
    private static func shade(isSolid: Bool, isDeep: Bool) -> [Gradient.Stop] {
        guard !isSolid else { return [.init(color: Palette.notch.color, location: 0)] }
        let top = isDeep ? 0.86 : 0.88, bottom = isDeep ? 0.62 : 0.34
        return (0...16).map { step in
            let part = Double(step) / 16, eased = part * part * (3 - 2 * part)
            return .init(color: Palette.notch.color.opacity(top + (bottom - top) * eased), location: part)
        }
    }
}

extension View {
    public func deskGlass(radius: CGFloat, isDeep: Bool = false) -> some View { modifier(DeskGlass(radius: radius, isDeep: isDeep)) }
}
