import AppKit
import DesignSystem
import SwiftUI

/// The lines of the prompter on a drum that turns by one line at a time. The spoken word lights up.
/// Made of layers: SwiftUI repainted the whole panel for every frame of a moving word, 22% of one core.
struct Drum: NSViewRepresentable {
    /// The lines lie on a cylinder. The spoken one is near the top, close to the camera.
    static let radius: CGFloat = 225, step: CGFloat = 0.16, focus: CGFloat = 58
    /// How strong the lines are, from the one before the spoken one.
    static let fade: [Float] = [0.3, 1, 0.74, 0.56, 0.4, 0.26, 0.12]

    /// Which line lies at this distance from the top, counted from the spoken one.
    static func line(at y: CGFloat) -> Int { Int((asin(min(max((y - focus) / radius, -1), 1)) / step).rounded()) }

    let script: Script
    let line: Int
    let word: Int
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var scale

    func makeNSView(context: Context) -> DrumView { DrumView() }
    func updateNSView(_ view: DrumView, context: Context) { view.show(script, line: line, word: isPlaying ? word : nil, spoken: word, isCalm: reduceMotion, scale: scale) }
}

final class DrumView: NSView {
    private struct Word {
        let plain: CATextLayer, lit: CATextLayer
        var state = State.ahead
    }
    private enum State { case ahead, now, spoken }

    private var script: Script?
    private var lines: [Int: (layer: CALayer, words: [Word])] = [:]
    private var current = 0, now: Int?, spoken = 0, isCalm = false, scale: CGFloat = 2
    private static let font = NSFont.systemFont(ofSize: PrompterStore.fontSize, weight: .semibold)
    private static let gap: CGFloat = 6.2
    private static let height = ceil(font.ascender - font.descender + font.leading)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DrumView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ script: Script, line: Int, word: Int?, spoken: Int, isCalm: Bool, scale: CGFloat) {
        let isNew = script.lines != self.script?.lines || scale != self.scale
        (self.script, current, now, self.spoken, self.isCalm, self.scale) = (script, line, word, spoken, isCalm, scale)
        if isNew { clear() }
        turn(animated: !isNew)
    }

    override func layout() {
        super.layout()
        clear()
        turn(animated: false)
    }

    private func clear() {
        lines.values.forEach { $0.layer.removeFromSuperlayer() }
        lines = [:]
    }

    private func turn(animated: Bool) {
        guard let script, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let first = max(current - 2, 0), wanted = first..<max(min(current + Drum.fade.count, script.lines.count), first)
        for (index, line) in lines where !wanted.contains(index) {
            line.layer.removeFromSuperlayer()
            lines[index] = nil
        }
        for index in wanted {
            let isNew = lines[index] == nil
            if isNew { lines[index] = make(script.lines[index]) }
            guard let line = lines[index]?.layer else { continue }
            let turn = CGFloat(index - current) * Drum.step
            var pose = CATransform3DIdentity
            pose.m34 = -1 / 500
            if !isCalm { pose = CATransform3DRotate(CATransform3DTranslate(pose, 0, 0, Drum.radius * (cos(turn) - 1)), turn, 1, 0, 0) }
            let moves = animated && !isNew
            move(line, "transform", to: NSValue(caTransform3D: pose), Motion.lyric, animated: moves && !isCalm)
            move(line, "position", to: NSValue(point: CGPoint(x: bounds.midX, y: bounds.height - Drum.focus - Drum.radius * sin(turn))), Motion.lyric, animated: moves && !isCalm)
            move(line, "opacity", to: NSNumber(value: Drum.fade.indices.contains(index - current + 1) ? Drum.fade[index - current + 1] : 0), Motion.lyric, animated: moves)
            light(index, first: script.lines[index].first, animated: moves)
        }
        CATransaction.commit()
    }

    private func light(_ index: Int, first: Int, animated: Bool) {
        for offset in lines[index]?.words.indices ?? 0..<0 {
            guard let word = lines[index]?.words[offset] else { continue }
            let number = first + offset, state: State = number == now ? .now : number < spoken ? .spoken : .ahead
            guard state != word.state else { continue }
            lines[index]?.words[offset].state = state
            move(word.plain, "opacity", to: NSNumber(value: state == .now ? 0 : state == .spoken ? 0.62 : 1), Motion.snappy, animated: animated)
            move(word.lit, "opacity", to: NSNumber(value: state == .now ? 1 : 0), Motion.snappy, animated: animated)
            for layer in [word.plain, word.lit] where !isCalm {
                move(layer, "transform.translation.y", to: NSNumber(value: state == .now ? 1.5 : 0), Motion.snappy, animated: animated)
            }
        }
    }

    /// Goes on from where the layer is on the screen, so a fast jump does not jerk.
    private func move(_ layer: CALayer, _ path: String, to value: NSValue, _ motion: MotionToken, animated: Bool) {
        if animated, layer.value(forKeyPath: path) as? NSValue == value { return }
        let from = (layer.presentation() ?? layer).value(forKeyPath: path)
        layer.setValue(value, forKeyPath: path)
        guard animated else { return layer.removeAnimation(forKey: path) }
        let spring = CASpringAnimation(perceptualDuration: motion.response, bounce: 1 - motion.damping)
        (spring.keyPath, spring.fromValue, spring.toValue, spring.duration) = (path, from, value, spring.settlingDuration)
        layer.add(spring, forKey: path)
    }

    private func make(_ line: Script.Line) -> (CALayer, [Word]) {
        let row = CALayer(), widths = line.words.map { ceil(($0 as NSString).size(withAttributes: [.font: Self.font]).width) }
        row.bounds = CGRect(x: 0, y: 0, width: widths.reduce(0, +) + Self.gap * CGFloat(max(widths.count - 1, 0)), height: Self.height)
        var words: [Word] = [], x: CGFloat = 0
        for (word, width) in zip(line.words, widths) {
            let place = CGRect(x: x, y: 0, width: width, height: Self.height)
            let plain = text(word, Palette.text.color, at: place), lit = text(word, Tone.apricot.color, at: place)
            lit.opacity = 0
            row.addSublayer(plain)
            row.addSublayer(lit)
            words.append(Word(plain: plain, lit: lit))
            x += width + Self.gap
        }
        layer?.addSublayer(row)
        return (row, words)
    }

    private func text(_ word: String, _ color: Color, at place: CGRect) -> CATextLayer {
        let layer = CATextLayer()
        (layer.string, layer.font, layer.fontSize, layer.contentsScale) = (word, Self.font, Self.font.pointSize, scale)
        layer.foregroundColor = NSColor(color).cgColor
        layer.frame = place
        return layer
    }
}

/// How far the text is. While it plays, one movement goes to the end.
struct ProgressLine: NSViewRepresentable {
    let progress: Double
    /// Seconds to the end, or nil while it stands.
    let remaining: Double?

    func makeNSView(context: Context) -> LineView { LineView() }
    func updateNSView(_ view: LineView, context: Context) { view.show(progress, remaining) }

    final class LineView: NSView {
        private let fill = CALayer()
        private var progress = 0.0, remaining: Double?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.backgroundColor = NSColor(Palette.text.color).withAlphaComponent(0.18).cgColor
            layer?.cornerRadius = 1.5
            layer?.masksToBounds = true
            fill.backgroundColor = NSColor(Tone.apricot.color).cgColor
            fill.cornerRadius = 1.5
            fill.anchorPoint = .zero
            layer?.addSublayer(fill)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("LineView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ progress: Double, _ remaining: Double?) {
            (self.progress, self.remaining) = (progress, remaining)
            place()
        }

        override func layout() {
            super.layout()
            place()
        }

        private func place() {
            guard bounds.width > 0 else { return }
            let width = max(bounds.width * progress, 3)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            fill.removeAnimation(forKey: "run")
            if let remaining, remaining > 0 {
                let run = CABasicAnimation(keyPath: "bounds.size.width")
                (run.fromValue, run.toValue, run.duration) = (width, bounds.width, remaining)
                fill.add(run, forKey: "run")
            }
            CATransaction.commit()
        }
    }
}
