import AppKit
import CoreVideo
import Metal
import SwiftUI

/// The bending glass as a SwiftUI view. SwiftUI calls it with every step of the panel's spring,
/// so the bent edge moves with the shape.
struct LensView: View, @MainActor Animatable {
    let lens: BackdropLens
    var form: NotchForm
    /// Faded in its own layer, so SwiftUI keeps the lens in step with the shape while it cannot be seen yet.
    let isVisible: Bool

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(form.size.width, form.size.height), form.bottomRadius) }
        set {
            form.size = CGSize(width: newValue.first.first, height: newValue.first.second)
            form.bottomRadius = newValue.second
        }
    }

    var body: some View {
        Surface(lens: lens, form: form, isVisible: isVisible)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Surface: NSViewRepresentable {
        let lens: BackdropLens
        let form: NotchForm
        let isVisible: Bool

        func makeNSView(context: Context) -> LensSurface {
            let view = LensSurface(renderer: lens.renderer)
            lens.surface = view
            return view
        }

        func updateNSView(_ view: LensSurface, context: Context) {
            view.form = form
            view.isVisible = isVisible
        }
    }
}

/// Draws when there is a new picture or a new shape, and otherwise does nothing.
final class LensSurface: NSView {
    static let colorSpace = CGColorSpace.displayP3

    var picture: CVPixelBuffer? {
        didSet {
            texture = picture.flatMap { renderer?.texture(from: $0) }
            draw()
        }
    }
    var form = NotchForm(size: .zero, topRadius: 0, bottomRadius: 0) {
        didSet { if form != oldValue { draw() } }
    }
    var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue, fade.duration) = (oldValue ? 1 : 0, isVisible ? 1 : 0, 0.15)
            metal.add(fade, forKey: "fade")
            metal.opacity = isVisible ? 1 : 0
        }
    }

    private let renderer: LensRenderer?
    private var texture: CVMetalTexture?
    private let metal = CAMetalLayer()

    init(renderer: LensRenderer?) {
        self.renderer = renderer
        super.init(frame: .zero)
        metal.device = renderer?.device
        metal.pixelFormat = LensRenderer.pixelFormat
        metal.colorspace = CGColorSpace(name: Self.colorSpace)
        // Shows each drawing together with SwiftUI's change to the shape.
        metal.presentsWithTransaction = true
        metal.opacity = 0
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LensSurface is only created in code") }

    override func makeBackingLayer() -> CALayer { metal }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// This view's area on its display, in points from the display's top left corner.
    var regionOnDisplay: CGRect? {
        guard let window, let screen = window.screen, bounds.width > 0, bounds.height > 0 else { return nil }
        let area = window.convertToScreen(convert(bounds, to: nil))
        return CGRect(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
    }

    override func layout() {
        super.layout()
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        draw()
    }

    private func draw() {
        guard let renderer, let source = texture.flatMap(CVMetalTextureGetTexture), bounds.width > 0, bounds.height > 0,
              let drawable = metal.nextDrawable(),
              let commands = renderer.encode(source, uniforms: .init(view: bounds.size, form: form, scale: scale), into: drawable.texture)
        else { return }
        // Keeps the captured picture alive until the graphics processor has read it.
        nonisolated(unsafe) let held = texture
        commands.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }
}
