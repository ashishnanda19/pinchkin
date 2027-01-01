import AppKit
import DesignSystem
import SwiftUI

/// A glass ball, filled with a liquid as far as `level` says. The busier, the livelier its waves.
struct Orb: View {
    let level: Double
    let tone: RGB
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    var body: some View {
        let ink = Palette.text.color
        OrbLiquid(level: level, tone: tone, isMoving: !reduceMotion)
            .background(ink.opacity(0.1))
            .clipShape(.circle)
            .overlay {
                if hasMoreContrast { Circle().strokeBorder(ink.opacity(0.7), lineWidth: 1) }
            }
            // The window that mirrors itself in the glass.
            .overlay(alignment: .topLeading) {
                Ellipse().fill(.white.opacity(0.3)).frame(width: side * 0.26, height: side * 0.13).blur(radius: side * 0.025).rotationEffect(.degrees(-38)).offset(x: side * 0.15, y: side * 0.15)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

private struct OrbLiquid: NSViewRepresentable {
    let level: Double
    let tone: RGB
    let isMoving: Bool

    func makeNSView(context: Context) -> OrbView { OrbView() }
    func updateNSView(_ view: OrbView, context: Context) { view.show(level: level, tone: tone, isMoving: isMoving) }
}

/// Two waves that run against each other. Core Animation moves them outside this process.
final class OrbView: NSView {
    private let rise = CALayer(), back = CAShapeLayer(), front = CAShapeLayer()
    private var level = 0.0, pace = -1, isMoving = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        back.opacity = 0.45
        rise.addSublayer(back)
        rise.addSublayer(front)
        layer?.addSublayer(rise)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("OrbView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(level: Double, tone: RGB, isMoving: Bool) {
        let color = NSColor(tone.color).withAlphaComponent(0.72).cgColor
        if front.fillColor != color {
            front.fillColor = color
            back.fillColor = color
        }
        let level = min(max(level, 0), 1), pace = isMoving ? Int((level * 3).rounded()) : -1
        if level != self.level {
            self.level = level
            climb()
        }
        if pace != self.pace || isMoving != self.isMoving {
            (self.pace, self.isMoving) = (pace, isMoving)
            wave()
        }
    }

    /// An empty ball keeps a little at the bottom, and a full one shows its surface.
    private var surface: CGFloat { bounds.height * (0.06 + 0.86 * level) }

    private func climb() {
        guard bounds.height > 0 else { return }
        let from = rise.presentation()?.position.y ?? rise.position.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rise.position.y = surface
        CATransaction.commit()
        guard isMoving else { return }
        let spring = CASpringAnimation(keyPath: "position.y")
        (spring.fromValue, spring.toValue, spring.damping, spring.stiffness) = (from, surface, 9, 60)
        spring.duration = min(spring.settlingDuration, 2)
        rise.add(spring, forKey: "climb")
    }

    override func layout() {
        super.layout()
        let side = bounds.width
        guard side > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rise.position = CGPoint(x: 0, y: surface)
        for (layer, swell) in [(front, side * 0.035), (back, side * 0.05)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -side, y: -side * 1.3))
            for x in stride(from: -side, through: 2 * side, by: 1.5) { path.addLine(to: CGPoint(x: x, y: swell * sin(x / side * 2 * .pi))) }
            path.addLine(to: CGPoint(x: 2 * side, y: -side * 1.3))
            path.closeSubpath()
            layer.path = path
        }
        CATransaction.commit()
        wave()
    }

    /// Layers lose their animations when the view leaves a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { wave() }
    }

    /// The same picture as at `shown`, but so that one more wave ends at most one wave from the middle.
    /// The liquid is three waves long: further away its end would come into view.
    nonisolated static func start(_ shown: Double, direction: Double, wave: Double) -> Double {
        let rest = shown.truncatingRemainder(dividingBy: wave)
        return rest * direction > 0 ? rest - direction * wave : rest
    }

    private func wave() {
        for (layer, direction) in [(front, 1.0), (back, -1.0)] {
            let shown = layer.presentation()?.value(forKeyPath: "transform.translation.x") as? Double ?? 0
            layer.removeAnimation(forKey: "wave")
            guard isMoving, bounds.width > 0 else { continue }
            let run = CABasicAnimation(keyPath: "transform.translation.x")
            // One whole wave, so the loop has no seam. It goes on from where the slower one was.
            let place = Self.start(shown, direction: direction, wave: bounds.width)
            (run.fromValue, run.toValue, run.repeatCount) = (place, place + direction * bounds.width, .infinity)
            run.duration = (direction > 0 ? 3.4 : 4.6) / (1 + Double(max(pace, 0)) * 0.6)
            layer.add(run, forKey: "wave")
        }
    }
}

/// Dots that run along a line, faster the more there is to carry. Nothing moves when nothing flows.
struct Stream: NSViewRepresentable {
    /// Bytes per second.
    let rate: Double
    let isBackwards: Bool
    let tone: RGB
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> StreamView { StreamView() }
    func updateNSView(_ view: StreamView, context: Context) { view.show(pace: Self.pace(rate), isBackwards: isBackwards, tone: tone, isMoving: !reduceMotion) }

    /// 0 to 5: each step is about ten times as much, from 1 KB/s.
    nonisolated static func pace(_ rate: Double) -> Int { rate < 1000 ? 0 : min(Int(log10(rate / 1000)) + 1, 5) }

    final class StreamView: NSView {
        private let line = CAShapeLayer()
        private var pace = -1, isBackwards = false, isMoving = false
        static let step = 9.0

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            line.fillColor = nil
            line.lineWidth = 3
            line.lineCap = .round
            line.lineDashPattern = [0.01, NSNumber(value: Self.step)]
            layer?.addSublayer(line)
            layer?.masksToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("StreamView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(pace: Int, isBackwards: Bool, tone: RGB, isMoving: Bool) {
            line.strokeColor = NSColor(tone.color).cgColor
            line.opacity = pace == 0 ? 0.3 : 1
            guard (pace, isBackwards, isMoving) != (self.pace, self.isBackwards, self.isMoving) else { return }
            (self.pace, self.isBackwards, self.isMoving) = (pace, isBackwards, isMoving)
            run()
        }

        override func layout() {
            super.layout()
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 2, y: bounds.midY))
            path.addLine(to: CGPoint(x: bounds.width - 2, y: bounds.midY))
            line.path = path
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { run() }
        }

        private func run() {
            line.removeAnimation(forKey: "run")
            guard isMoving, pace > 0 else { return }
            let run = CABasicAnimation(keyPath: "lineDashPhase")
            (run.fromValue, run.toValue, run.repeatCount, run.duration) = (0, isBackwards ? Self.step : -Self.step, .infinity, 1.1 / Double(pace))
            line.add(run, forKey: "run")
        }
    }
}

/// Rings that leave a switch while someone can be heard.
struct Ripples: NSViewRepresentable {
    let isOn: Bool
    let tone: RGB
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> RippleView { RippleView() }
    func updateNSView(_ view: RippleView, context: Context) { view.show(isOn: isOn && !reduceMotion, tone: tone) }

    final class RippleView: NSView {
        private let rings = (0..<3).map { _ in CAShapeLayer() }
        private var isOn = false

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for ring in rings {
                ring.fillColor = nil
                ring.lineWidth = 1.5
                ring.opacity = 0
                layer?.addSublayer(ring)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("RippleView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(isOn: Bool, tone: RGB) {
            rings.forEach { $0.strokeColor = NSColor(tone.color).cgColor }
            guard isOn != self.isOn else { return }
            self.isOn = isOn
            run()
        }

        override func layout() {
            super.layout()
            for ring in rings {
                ring.bounds = bounds
                ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
                ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { run() }
        }

        private func run() {
            let now = CACurrentMediaTime()
            for (index, ring) in rings.enumerated() {
                ring.removeAnimation(forKey: "ring")
                guard isOn else { continue }
                let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                (grow.fromValue, grow.toValue) = (0.66, 1)
                fade.values = [0, 0.8, 0]
                both.animations = [grow, fade]
                (both.duration, both.repeatCount, both.beginTime) = (2.4, .infinity, now + Double(index) * 0.8)
                both.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ring.add(both, forKey: "ring")
            }
        }
    }
}
