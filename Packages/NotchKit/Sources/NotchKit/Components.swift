import AppKit
import DesignSystem
import SwiftUI

/// Artwork, or a music note on plain grey. In the panel it is one image that grows and shrinks.
struct ArtworkView: View {
    let image: CGImage?
    let side: CGFloat
    let radius: CGFloat
    var namespace: Namespace.ID?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                RGB(hex: 0x3A3A40).color
                Image(systemName: "music.note")
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.semibold)
                    .scaleEffect(0.42)
                    .foregroundStyle(Palette.text.color.opacity(0.8))
            }
        }
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        // Matched before the fixed frame, so the image itself resizes during the morph.
        .matchedArtwork(namespace)
        .frame(width: side, height: side)
    }
}

/// One line of semibold text. If it does not fit, it waits a second and then scrolls slowly in a loop.
struct MarqueeText: View {
    let text: String
    var letters: CGFloat = 14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    private var overflows: Bool { textWidth > boxWidth + 1 && boxWidth > 0 }

    var body: some View {
        Text(text)
            .font(.system(size: letters, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(overflows && !reduceMotion ? 0 : 1)
            // Without the scrolling, the end of a long title shows on pointing at it.
            .help(overflows && reduceMotion ? text : "")
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { boxWidth = $0 }
            .background(alignment: .leading) {
                Text(text).font(.system(size: letters, weight: .semibold)).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { textWidth = $0 }
            }
            .overlay { if overflows && !reduceMotion { RunningText(text: text, letters: letters).accessibilityHidden(true) } }
    }
}

/// The scrolling itself. A layer, because SwiftUI would paint the glass around it again for every frame: 17% of one core.
private struct RunningText: NSViewRepresentable {
    let text: String
    let letters: CGFloat

    func makeNSView(context: Context) -> RunningView { RunningView() }
    func updateNSView(_ view: RunningView, context: Context) { view.show(text, letters: letters) }

    final class RunningView: NSView {
        private static let gap: CGFloat = 48, pointsPerSecond: CGFloat = 28
        private let belt = CALayer(), copies = [CALayer(), CALayer()], ends = CAGradientLayer()
        private var text = "", letters: CGFloat = 0, width: CGFloat = 0

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            belt.anchorPoint = .zero
            copies.forEach { ($0.anchorPoint, $0.contentsGravity) = (.zero, .center); belt.addSublayer($0) }
            layer?.addSublayer(belt)
            // The text runs out on the right instead of being cut.
            (ends.startPoint, ends.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            ends.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
            layer?.mask = ends
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("RunningView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ text: String, letters: CGFloat) {
            guard (text, letters) != (self.text, self.letters) else { return }
            (self.text, self.letters) = (text, letters)
            draw()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { draw() }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            draw()
        }

        private func draw() {
            let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: letters, weight: .semibold), .foregroundColor: NSColor(Palette.text.color)])
            let size = line.size(), scale = window?.backingScaleFactor ?? 2
            width = size.width.rounded(.up)
            let image = NSImage(size: CGSize(width: width, height: size.height.rounded(.up)), flipped: false) { _ in
                line.draw(at: .zero)
                return true
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, copy) in copies.enumerated() {
                (copy.contents, copy.contentsScale) = (image.layerContents(forContentsScale: scale), scale)
                copy.frame = CGRect(x: CGFloat(index) * (width + Self.gap), y: 0, width: width, height: image.size.height)
            }
            CATransaction.commit()
            needsLayout = true
            run()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let height = copies[0].bounds.height
            belt.frame = CGRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: 2 * width + Self.gap, height: height)
            ends.frame = bounds.insetBy(dx: 0, dy: -4)
            ends.locations = [0, NSNumber(value: max(1 - 14 / max(bounds.width, 1), 0)), 1]
            CATransaction.commit()
        }

        private func run() {
            belt.removeAnimation(forKey: "run")
            guard window != nil, width > 0 else { return }
            let run = CABasicAnimation(keyPath: "transform.translation.x"), way = width + Self.gap
            (run.fromValue, run.toValue, run.duration, run.repeatCount) = (0, -way, way / Self.pointsPerSecond, .infinity)
            run.beginTime = CACurrentMediaTime() + 1
            belt.add(run, forKey: "run")
        }
    }
}

/// Decorative bars. They follow a fixed pattern, not the sound.
/// Core Animation runs them outside this process, so they cost the app almost no CPU.
struct AudioBars: NSViewRepresentable {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.isAnimating = isPlaying && !reduceMotion }

    final class BarsView: NSView {
        private static let patterns: [[Double]] = [
            [0.35, 0.9, 0.5, 1.0, 0.35], [0.8, 0.4, 1.0, 0.55, 0.8],
            [0.5, 1.0, 0.35, 0.75, 0.5], [0.9, 0.5, 0.7, 0.3, 0.9],
        ]
        private static let durations = [1.1, 0.9, 1.3, 1.0]
        private static let still = 0.3
        private let bars = patterns.map { _ in CALayer() }

        var isAnimating = false {
            didSet { if isAnimating != oldValue { updateAnimations() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for bar in bars {
                bar.backgroundColor = NSColor(Palette.primary.color).cgColor
                bar.transform = CATransform3DMakeScale(1, Self.still, 1)
                layer?.addSublayer(bar)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("BarsView is only created in code") }

        override func layout() {
            super.layout()
            let gap: CGFloat = 2
            let width = (bounds.width - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                bar.position = CGPoint(x: width / 2 + CGFloat(i) * (width + gap), y: bounds.midY)
                bar.cornerRadius = width / 2
            }
            CATransaction.commit()
        }

        /// Layers lose their animations when the view leaves a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { updateAnimations() }
        }

        private func updateAnimations() {
            for (i, bar) in bars.enumerated() {
                bar.removeAnimation(forKey: "bars")
                guard isAnimating else { continue }
                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = Self.patterns[i]
                animation.duration = Self.durations[i]
                animation.repeatCount = .infinity
                animation.calculationMode = .cubic
                bar.add(animation, forKey: "bars")
            }
        }
    }
}
