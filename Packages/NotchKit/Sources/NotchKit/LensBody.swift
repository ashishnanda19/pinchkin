import DesignSystem
import SwiftUI

/// The panel's surface: black at the top like the notch, clearing into Liquid Glass at the bottom.
struct LensBody: View {
    let shape: NotchShape
    let lens: BackdropLens
    /// The open form, which fixes where the black ends even while the shape moves.
    let openForm: NotchForm
    /// Height of the closed shape. The panel is solid black down to here, so it has no seam with the notch.
    let solidHeight: CGFloat
    /// Middle of the band of light, from the top.
    let lightY: CGFloat
    let isOpen: Bool
    /// More black behind the small text of the tools.
    let isDeep: Bool
    /// The band of light belongs to the music. On the other tabs it would run behind small text.
    let showsLight: Bool
    let isPlaying: Bool
    let trackID: String?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    private var showsGlass: Bool { isOpen && !isSolid }
    private var showsLens: Bool { lens.isShowing && !isSolid }
    private var isSolid: Bool { reduceTransparency || hasMoreContrast }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                // Follows the panel's state only. Changing it when the lens appears makes macOS play a transition
                // of its own at full size, outside the moving shape.
                .glassEffect(showsGlass ? .clear : .identity, in: shape)
                .opacity(showsLens ? 0 : PanelGlass.glassOpacity)
            ZStack(alignment: .top) {
                if lens.isEnabled { LensView(lens: lens, form: shape.form, isVisible: showsLens) }
                shade
                PrismLight(isOpen: isOpen && showsLight, isPlaying: isPlaying, trackID: trackID)
                    .frame(width: openForm.size.width, height: NotchLayout.lightHeight)
                    .offset(y: lightY - NotchLayout.lightHeight / 2)
            }
            .clipShape(shape)
            rim
        }
    }

    /// Black, thinning towards the bottom.
    private var shade: some View {
        VStack(spacing: 0) {
            LinearGradient(stops: PanelGlass.shadeStops(notch: solidHeight, height: openForm.size.height, isGlass: showsGlass, isDeep: isDeep),
                           startPoint: .top, endPoint: .bottom)
                .frame(height: openForm.size.height)
            // The opening spring stretches the shape a little past its final height.
            Palette.notch.color.opacity(!showsGlass ? 1 : isDeep ? PanelGlass.deepBottom : PanelGlass.shadeBottom)
        }
    }

    /// Light along the sides and the bottom corners, strongest at the bottom. None beside or above the notch.
    private var rim: some View {
        let side = hasMoreContrast ? PanelGlass.clearRimSide : PanelGlass.rimSide, bottom = hasMoreContrast ? PanelGlass.clearRimBottom : PanelGlass.rimBottom
        return ZStack {
            shape.stroke(.white.opacity(PanelGlass.rimGlow), lineWidth: PanelGlass.rimGlowWidth)
                .blur(radius: PanelGlass.rimGlowBlur)
                .clipShape(shape)
            shape.stroke(.white, lineWidth: PanelGlass.rimWidth)
        }
        .mask {
            let height = openForm.size.height
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: .clear, location: solidHeight / height),
                                       .init(color: .white.opacity(side), location: 0.6),
                                       .init(color: .white.opacity(bottom), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
                Color.white.opacity(bottom)
            }
        }
        .opacity(isOpen ? 1 : 0)
        .allowsHitTesting(false)
    }
}
