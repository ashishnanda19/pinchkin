import SwiftUI

/// A bar that is set by clicking or dragging. Values go from 0 to 1.
public struct DragBar: View {
    private let value: Double
    /// How long a small change takes. The timeline flows from one tick to the next.
    private let glide: TimeInterval
    /// A faint light passes over the bar now and then.
    private let shines: Bool
    private let onMove: (Double) -> Void
    private let onEnd: (Double) -> Void
    private let onDrag: (Bool) -> Void
    @State private var isDragged = false
    @State private var hovering = false
    @Environment(\.hasMoreContrast) private var hasMoreContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(value: Double, glide: TimeInterval = 0.15, shines: Bool = false, onMove: @escaping (Double) -> Void = { _ in }, onEnd: @escaping (Double) -> Void = { _ in }, onDrag: @escaping (Bool) -> Void = { _ in }) {
        (self.value, self.glide, self.shines, self.onMove, self.onEnd, self.onDrag) = (value, glide, shines, onMove, onEnd, onDrag)
    }

    public var body: some View {
        BarLight(value: min(max(value, 0), 1), glide: isDragged || reduceMotion ? 0 : glide, isAwake: isDragged || hovering, shines: shines && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled, hasMoreContrast: hasMoreContrast)
            .overlay {
                GeometryReader { proxy in
                    let width = max(proxy.size.width, 1)
                    Color.clear.contentShape(.rect).gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                if !isDragged {
                                    isDragged = true
                                    onDrag(true)
                                }
                                onMove(min(max(drag.location.x / width, 0), 1))
                            }
                            .onEnded { drag in
                                onEnd(min(max(drag.location.x / width, 0), 1))
                                isDragged = false
                                onDrag(false)
                            })
                }
            }
            .onPointer { hovering = $0 }
            .onDisappear { if isDragged { onDrag(false) } }
    }
}

/// The picture of a bar: a groove, filled with light that gets brighter towards its end. Under the pointer it grows and
/// shows a knob. Everything that moves is a layer, because SwiftUI would repaint the glass around it for every frame.
private struct BarLight: NSViewRepresentable {
    let value: Double
    let glide: TimeInterval
    let isAwake: Bool
    let shines: Bool
    let hasMoreContrast: Bool

    func makeNSView(context: Context) -> BarLayers { BarLayers() }
    func updateNSView(_ view: BarLayers, context: Context) { view.show(self) }

    final class BarLayers: NSView {
        private let groove = CALayer(), fill = CAGradientLayer(), halo = CAGradientLayer(), knob = CALayer()
        /// The passing light, once in the groove and once, brighter, in the filled part.
        private let shineBelow = CAGradientLayer(), shineAbove = CAGradientLayer()
        private var shown: BarLight?
        private var shineWidth: CGFloat = 0

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for part in [groove, halo, fill, knob] { layer?.addSublayer(part) }
            (groove.masksToBounds, fill.masksToBounds) = (true, true)
            (fill.startPoint, fill.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            fill.anchorPoint = CGPoint(x: 0, y: 0.5)
            halo.type = .radial
            (halo.startPoint, halo.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
            // Fades like real light, without an edge.
            halo.colors = [0.42, 0.2, 0.07, 0.015, 0].map { CGColor(gray: 1, alpha: $0) }
            halo.bounds.size = CGSize(width: 34, height: 34)
            knob.bounds.size = CGSize(width: 12, height: 12)
            knob.cornerRadius = 6
            knob.backgroundColor = CGColor(gray: 1, alpha: 1)
            (knob.shadowOpacity, knob.shadowRadius, knob.shadowOffset) = (0.45, 2.5, CGSize(width: 0, height: -1))
            knob.shadowPath = CGPath(ellipseIn: knob.bounds, transform: nil)
            for (shine, strength, parent) in [(shineBelow, 0.3, groove), (shineAbove, 1, fill as CALayer)] {
                (shine.startPoint, shine.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
                shine.colors = [0, strength, 0].map { CGColor(gray: 1, alpha: $0) }
                shine.bounds.size = CGSize(width: 76, height: 12)
                shine.position = CGPoint(x: -76, y: 0)
                parent.addSublayer(shine)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("BarLayers is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            if let shown { place(shown, in: 0) }
        }

        /// Layers lose their animations when the view leaves a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            shineWidth = 0
            if window != nil { shine() }
        }

        func show(_ new: BarLight) {
            let old = shown
            shown = new
            guard bounds.width > 0 else { return }
            let isJump = old.map { abs($0.value - new.value) > 0.02 } ?? true
            if old == nil { place(new, in: 0) } else if old?.isAwake != new.isAwake || (isJump && new.glide > 0) { place(new, in: 0.22, .easeOut) } else { place(new, in: new.glide, .linear) }
            if old?.shines != new.shines { shine() }
        }

        private func place(_ bar: BarLight, in seconds: TimeInterval, _ timing: CAMediaTimingFunctionName = .linear) {
            let size = bounds.size, middle = size.height / 2, height: CGFloat = bar.isAwake ? 8 : 5, end = size.width * bar.value
            CATransaction.begin()
            CATransaction.setDisableActions(seconds == 0)
            CATransaction.setAnimationDuration(seconds)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: timing))
            groove.bounds.size = CGSize(width: size.width, height: height)
            groove.position = CGPoint(x: size.width / 2, y: middle)
            // Dark enough to keep both parts apart where the light of the panel passes behind the bar.
            groove.backgroundColor = bar.hasMoreContrast ? CGColor(gray: 0.62, alpha: 0.73) : CGColor(gray: 0.4, alpha: 0.6)
            fill.bounds.size = CGSize(width: end, height: height)
            fill.position = CGPoint(x: 0, y: middle)
            fill.colors = [bar.hasMoreContrast ? 1 : 0.66, 1].map { CGColor(gray: 1, alpha: $0) }
            (groove.cornerRadius, fill.cornerRadius) = (height / 2, height / 2)
            halo.position = CGPoint(x: end, y: middle)
            halo.opacity = bar.hasMoreContrast || bar.value == 0 ? 0 : bar.isAwake ? 1 : bar.shines ? 0.75 : 0.35
            knob.position = CGPoint(x: min(max(end, 5), max(size.width - 5, 5)), y: middle)
            knob.opacity = bar.isAwake ? 1 : 0
            knob.transform = bar.isAwake ? CATransform3DIdentity : CATransform3DMakeScale(0.4, 0.4, 1)
            CATransaction.commit()
            if shineWidth != size.width { shine() }
        }

        /// It takes two and a half seconds from one end to the other, and then rests for three and a half.
        private func shine() {
            guard shown?.shines == true, bounds.width > 0 else {
                [shineBelow, shineAbove].forEach { $0.removeAllAnimations() }
                shineWidth = bounds.width
                return
            }
            shineWidth = bounds.width
            let pass = CAKeyframeAnimation(keyPath: "position.x")
            pass.values = [-40, bounds.width + 40, bounds.width + 40]
            pass.keyTimes = [0, 0.42, 1]
            pass.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
            pass.duration = 6
            pass.repeatCount = .infinity
            // A fixed start, so that it goes on where it was when SwiftUI attaches the view again.
            pass.beginTime = 0.001
            for layer in [shineBelow, shineAbove] {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.position = CGPoint(x: -76, y: 4)
                CATransaction.commit()
                layer.add(pass, forKey: "pass")
            }
        }
    }
}
