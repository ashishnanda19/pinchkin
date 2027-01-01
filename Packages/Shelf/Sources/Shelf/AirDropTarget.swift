import AppKit
import Core
import DesignSystem
import SwiftUI

/// Sends what is dropped on it. A click sends the selected items, or the whole shelf.
/// It leans towards a file that comes near, and sends out rings while the file is over it.
struct AirDropTarget: View {
    let ids: [UUID]
    /// Goes up with every sending.
    let launches: Int
    let isTargeted: Bool
    let dragPoint: CGPoint?
    let send: (AppAction) -> Void

    static let side: CGFloat = 60

    @State private var hovering = false
    @State private var frame = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 0 far away, 1 on the icon.
    private var pull: Double {
        guard let dragPoint, !reduceMotion else { return 0 }
        return max(0, 1 - hypot(dragPoint.x - frame.midX, dragPoint.y - frame.midY) / 190)
    }

    private var lean: CGSize {
        guard let dragPoint, !reduceMotion else { return .zero }
        let (x, y) = (dragPoint.x - frame.midX, dragPoint.y - frame.midY), distance = max(hypot(x, y), 1)
        return CGSize(width: x / distance * 6 * pull, height: y / distance * 4 * pull)
    }

    var body: some View {
        let isAwake = isTargeted || (hovering && !ids.isEmpty)
        Button { send(.shelf(.airDrop(ids))) } label: {
            VStack(spacing: 5) {
                ZStack {
                    Rings(isOn: isTargeted && !reduceMotion, launches: reduceMotion ? 0 : launches)
                    if let icon = AirDropIcon.image {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .scaleEffect(1 + 0.1 * pull + (isAwake ? 0.05 : 0))
                .offset(lean)
                Text(isTargeted ? "Let go to send" : "AirDrop")
                    .font(.system(size: 11.5, weight: .semibold))
                    .contentTransition(.opacity)
                    .localShade(PanelGlass.labelShade, reach: 11)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onPointer { hovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FilesSpace.name)) } action: { frame = $0 }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: isAwake)
        .animation(Motion.snappy.animation, value: dragPoint)
        // Without items it stays a place to drop on, so it is not greyed out.
        .allowsHitTesting(!ids.isEmpty)
        .help(ids.isEmpty ? "Drop files here to send them" : ids.count == 1 ? "Send 1 item" : "Send \(ids.count) items")
        .accessibilityLabel("AirDrop")
        .accessibilityHint(ids.isEmpty ? "Drop files here to send them" : "Sends the selected items, or the whole shelf")
    }
}

/// Apple's own icon, read from this Mac and never copied into the app.
public enum AirDropIcon {
    @MainActor public static let image: NSImage? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder.Open-AirDrop").map { NSWorkspace.shared.icon(forFile: $0.path) }
        ?? NSSharingService(named: .sendViaAirDrop)?.image
}

/// Coordinates of the whole files tab, in which drags are reported.
enum FilesSpace {
    static let name = "files"
}

/// Rings that leave the icon: one after the other while a file is over it, and a single one when something is sent.
/// Core Animation moves them outside this process.
private struct Rings: NSViewRepresentable {
    let isOn: Bool
    let launches: Int

    func makeNSView(context: Context) -> RingsView { RingsView(launches: launches) }
    func updateNSView(_ view: RingsView, context: Context) { view.show(isOn: isOn, launches: launches) }
}

private final class RingsView: NSView {
    private let rings = (0..<3).map { _ in CAShapeLayer() }, burst = CAShapeLayer()
    private var isOn = false
    private var launches: Int

    init(launches: Int) {
        self.launches = launches
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for ring in rings + [burst] {
            ring.fillColor = nil
            ring.strokeColor = NSColor(Palette.signalLight.color).cgColor
            ring.lineWidth = 1.5
            ring.opacity = 0
            layer?.addSublayer(ring)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("RingsView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Follows the outline of the icon, which leaves a margin inside its picture.
        let outline = bounds.insetBy(dx: bounds.width * 0.1, dy: bounds.height * 0.1)
        for ring in rings + [burst] {
            ring.frame = bounds
            ring.path = CGPath(roundedRect: outline, cornerWidth: outline.width * 0.225, cornerHeight: outline.width * 0.225, transform: nil)
        }
        CATransaction.commit()
    }

    /// Layers lose their animations when the view leaves a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { apply() }
    }

    func show(isOn: Bool, launches: Int) {
        if launches != self.launches {
            self.launches = launches
            burst.add(growing(to: 1.8, for: 0.7), forKey: "burst")
        }
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        apply()
    }

    private func growing(to size: Double, for duration: Double) -> CAAnimationGroup {
        let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
        (grow.fromValue, grow.toValue, fade.fromValue, fade.toValue) = (1, size, 0.9, 0)
        both.animations = [grow, fade]
        both.duration = duration
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return both
    }

    private func apply() {
        for (index, ring) in rings.enumerated() {
            ring.removeAnimation(forKey: "ring")
            guard isOn, window != nil else { continue }
            let wave = growing(to: 1.6, for: 1.5)
            wave.repeatCount = .infinity
            wave.beginTime = ring.convertTime(CACurrentMediaTime(), from: nil) + Double(index) * 0.5
            ring.add(wave, forKey: "ring")
        }
    }
}
