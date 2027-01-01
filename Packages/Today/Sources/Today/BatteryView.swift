import AppKit
import DesignSystem
import SwiftUI

/// A small vessel, filled as far as the battery is. The surface moves only while it charges.
public struct BatteryView: View {
    let state: BatteryState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    public nonisolated static let width: CGFloat = 46

    public init(state: BatteryState) { self.state = state }

    public var body: some View {
        HStack(spacing: 1) {
            if state.isPluggedIn {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
            }
            Text("\(state.level)")
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(state.level)))
        }
        .frame(width: Self.width, height: 22)
        .background {
            Liquid(level: Double(state.level) / 100, isMoving: state.isCharging && !reduceMotion, isLow: state.isLow, isPluggedIn: state.isPluggedIn)
                .background(Palette.text.color.opacity(0.12))
                .clipShape(.capsule)
        }
        .overlay { Capsule().strokeBorder(Palette.text.color.opacity(hasMoreContrast ? 0.7 : 0), lineWidth: 1) }
        .animation(reduceMotion ? Motion.crossFade : Motion.lyric.animation, value: state)
        .help(state.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery: \(state.summary)")
        .accessibilityAddTraits(.isStaticText)
    }
}

/// One plain colour for each situation. Dim enough for white numbers on it.
struct BatteryTone {
    let base: RGB
    let opacity: Double

    init(isLow: Bool, isCharging: Bool) {
        (base, opacity) = isLow ? (RGB(hex: 0xE5484D), 0.75) : isCharging ? (RGB(hex: 0x34C759), 0.55) : (Palette.text, 0.34)
    }

    var color: Color { base.color.opacity(opacity) }
}

/// The filling. Core Animation moves the wave, outside this process.
private struct Liquid: NSViewRepresentable {
    let level: Double
    let isMoving: Bool
    let isLow: Bool
    let isPluggedIn: Bool

    func makeNSView(context: Context) -> LiquidView { LiquidView() }
    func updateNSView(_ view: LiquidView, context: Context) { view.show(level: level, isMoving: isMoving, isLow: isLow, isPluggedIn: isPluggedIn) }
}

final class LiquidView: NSView {
    private let fill = CALayer()
    private let wave = CAShapeLayer()
    private var level = 0.0
    private var isMoving = false
    private static let length: CGFloat = 11

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        fill.mask = wave
        layer?.addSublayer(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LiquidView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(level: Double, isMoving: Bool, isLow: Bool, isPluggedIn: Bool) {
        fill.backgroundColor = NSColor(BatteryTone(isLow: isLow, isCharging: isMoving || isPluggedIn).color).cgColor
        let changed = level != self.level || isMoving != self.isMoving
        (self.level, self.isMoving) = (level, isMoving)
        if changed { place() }
    }

    override func layout() {
        super.layout()
        place()
    }

    /// Layers lose their animations when the view leaves a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { place() }
    }

    /// The liquid stands on its side: its surface is the right edge, and the wave runs along it.
    private func place() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        let edge = bounds.width * level, swell: CGFloat = level >= 1 ? 0 : 1.6
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -2, y: -Self.length))
        path.addLine(to: CGPoint(x: edge, y: -Self.length))
        for y in stride(from: -Self.length, through: bounds.height + Self.length, by: 1) {
            path.addLine(to: CGPoint(x: edge + swell * sin(y / Self.length * 2 * .pi), y: y))
        }
        path.addLine(to: CGPoint(x: -2, y: bounds.height + Self.length))
        path.closeSubpath()
        wave.path = path
        wave.removeAnimation(forKey: "wave")
        if isMoving {
            let run = CABasicAnimation(keyPath: "transform.translation.y")
            // One full wave, so the loop has no seam.
            (run.fromValue, run.toValue, run.duration, run.repeatCount) = (0, Self.length, 1.6, .infinity)
            wave.add(run, forKey: "wave")
        }
        CATransaction.commit()
    }
}
