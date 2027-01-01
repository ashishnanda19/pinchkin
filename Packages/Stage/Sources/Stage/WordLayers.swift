import AppKit
import DesignSystem
import QuartzCore

/// Shows the words. Their container's clock is the song's position, so Core Animation keeps them in time
/// by itself, outside this process, and pausing or seeking only moves that clock.
@MainActor
final class WordLayers {
    let root = CALayer()
    /// Song position 0 on the layer clock. Core Animation reads a begin time of 0 as "now", so it must never occur.
    private static let origin: TimeInterval = 1000
    /// How long before they appear words are prepared.
    private static let horizon: TimeInterval = 1.2

    private var words: [StageWord] = []
    private var layers: [Int: CALayer] = [:]
    private var preparing: [Int: Task<Void, Never>] = [:]
    private var glow = CGColor(gray: 1, alpha: 1)
    private var height: CGFloat = 1000
    private var widest: CGFloat = 800
    private var scale: CGFloat = 2
    private var space = WordPicture.sRGB
    private var isCalm = false
    /// On the lock screen: words leave without flying out, and move at 60 pictures a second at most.
    private var staysUp = false

    init() { root.speed = 0 }

    func layOut(height: CGFloat, widest: CGFloat, scale: CGFloat, space: CGColorSpace) {
        guard (height, widest, scale) != (self.height, self.widest, self.scale) || space != self.space else { return }
        (self.height, self.widest, self.scale, self.space) = (height, widest, scale, space)
        clear()
    }

    func show(_ words: [StageWord], glow: CGColor, isCalm: Bool, staysUp: Bool) {
        guard words != self.words || glow != self.glow || isCalm != self.isCalm || staysUp != self.staysUp else { return }
        (self.words, self.glow, self.isCalm, self.staysUp) = (words, glow, isCalm, staysUp)
        clear()
    }

    func sync(position: TimeInterval, rate: Double) {
        root.speed = Float(rate)
        root.timeOffset = position + Self.origin
        root.beginTime = CACurrentMediaTime()
        refill(at: position)
    }

    /// Prepares the words that come next and drops those that have passed.
    func refill(at position: TimeInterval) {
        let wanted = words.indices.filter {
            (words[$0].pauseEnd ?? words[$0].start + WordTimeline.longestStay) > position - 1 && WordTimeline.appears($0, in: words) < position + Self.horizon
        }
        for (index, layer) in layers where !wanted.contains(index) {
            layer.removeFromSuperlayer()
            layers[index] = nil
        }
        for (index, task) in preparing where !wanted.contains(index) {
            task.cancel()
            preparing[index] = nil
        }
        for index in wanted where layers[index] == nil && preparing[index] == nil {
            let request = WordPicture.Request(text: words[index].text, size: height * 0.115, widest: widest, scale: scale, space: space, glow: glow)
            preparing[index] = Task { [weak self] in
                let picture = await WordPicture.make(request)
                guard !Task.isCancelled, let self, let picture else { return }
                preparing[index] = nil
                add(picture, at: index)
            }
        }
    }

    private func clear() {
        layers.values.forEach { $0.removeFromSuperlayer() }
        preparing.values.forEach { $0.cancel() }
        (layers, preparing) = ([:], [:])
    }

    private func add(_ picture: WordPicture, at index: Int) {
        let flight = WordTimeline.flight(of: index, in: words, isCalm: isCalm, staysUp: staysUp)
        guard let first = flight.first, let last = flight.last else { return }
        let length = last.time - first.time
        func layer(_ image: CGImage, _ frame: CGRect) -> CALayer {
            let layer = CALayer()
            layer.contents = image
            layer.frame = frame
            layer.opacity = 0
            return layer
        }
        func animation(_ path: String, _ value: (WordPose) -> Any) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = flight.map { value($0.pose) }
            animation.keyTimes = flight.map { NSNumber(value: ($0.time - first.time) / length) }
            // Fast at first, then settling, except for the exit, which speeds up towards the viewer.
            animation.timingFunctions = flight.indices.dropFirst().map {
                CAMediaTimingFunction(name: $0 >= flight.count - 2 ? .easeIn : .easeOut)
            }
            animation.beginTime = first.time + Self.origin
            animation.duration = length
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            if staysUp { animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) }
            return animation
        }
        let height = self.height
        let holder = CALayer(), sharp = layer(picture.sharp, picture.frame), soft = layer(picture.soft, picture.frame), streak = layer(picture.streak, picture.streakFrame)
        holder.add(animation("transform") { pose in
            var t = CATransform3DMakeTranslation(pose.x * height, pose.y * height, 0)
            t = CATransform3DRotate(t, pose.turn * .pi / 180, 0, 0, 1)
            return CATransform3DScale(t, pose.scale, pose.scale, 1)
        }, forKey: "move")
        for layer in [sharp, soft] { layer.add(animation("opacity") { $0.opacity * (1 - $0.streak) }, forKey: "fade") }
        streak.add(animation("opacity") { $0.opacity * $0.streak }, forKey: "fade")
        (staysUp ? [soft, sharp] : [streak, soft, sharp]).forEach(holder.addSublayer)
        // Words further away are drawn behind nearer ones.
        holder.zPosition = -CGFloat(index)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(holder)
        CATransaction.commit()
        layers[index] = holder
    }
}

/// One word as three pictures: sharp, its glow, and stretched away from the distance it came from.
struct WordPicture: @unchecked Sendable {
    let sharp: CGImage
    let soft: CGImage
    let streak: CGImage
    /// Around the middle of the word, in points.
    let frame: CGRect
    let streakFrame: CGRect

    struct Request: @unchecked Sendable {
        let text: String
        let size: CGFloat
        let widest: CGFloat
        let scale: CGFloat
        /// The screen's own colours. Core Animation converts pictures in any other space on the main thread.
        let space: CGColorSpace
        let glow: CGColor
    }

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    /// Blue, green, red, opacity: the order Core Animation uses itself. It redraws any other on the main thread.
    static let pixelOrder = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    // Neither needs fine detail. The glow lies under the sharp word, so it may not get too coarse.
    private static let glowDetail: CGFloat = 0.25, streakDetail: CGFloat = 0.125

    /// Returns nil when the word is no longer needed.
    @concurrent
    static func make(_ request: Request) async -> WordPicture? {
        // Laid out once and drawn three times: finding the glyphs costs more than drawing them.
        let lettering = Lettering(request.text, size: request.size, weight: .heavy, widest: request.widest)
        let margin = ceil(request.size * 0.45), scale = request.scale * streakDetail
        guard !Task.isCancelled, let sharp = lettering.draw(scale: request.scale, space: request.space, margin: margin),
              !Task.isCancelled, let soft = lettering.draw(scale: request.scale * glowDetail, space: request.space, glow: request.glow, margin: margin),
              !Task.isCancelled, let plain = lettering.draw(scale: scale, space: request.space, margin: margin),
              let streak = stretched(plain.image, space: request.space) else { return nil }
        let size = sharp.size
        return WordPicture(sharp: sharp.image, soft: soft.image, streak: streak.image,
                           frame: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
                           streakFrame: CGRect(x: streak.area.minX / scale - size.width / 2, y: streak.area.minY / scale - size.height / 2,
                                               width: streak.area.width / scale, height: streak.area.height / scale))
    }

    /// Smears a word away from a point above it. Each pass averages the result with a grown copy of itself,
    /// so five passes give the average of 32 sizes. `area` is measured from the picture's lower left corner.
    /// Works on opacity alone, because a word has one colour. Core Graphics took several times as long for the same.
    static func stretched(_ image: CGImage, space: CGColorSpace = sRGB) -> (image: CGImage, area: CGRect)? {
        let (w, h) = (CGFloat(image.width), CGFloat(image.height)), passes = 5, reach = 1.9
        let area = CGRect(x: -w * 0.6, y: -h * 2, width: w * 2.2, height: h * 3.1).integral
        let (columns, rows) = (Int(area.width), Int(area.height)), info = pixelOrder
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        guard let context = CGContext(data: &bytes, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4, space: space, bitmapInfo: info)
        else { return nil }
        context.draw(image, in: CGRect(x: -area.minX, y: -area.minY, width: w, height: h))
        var current = (0..<columns * rows).map { Float(bytes[$0 * 4 + 3]) }, next = current

        // Rows count from the top, so the point above the word has a negative row.
        let centreX = Float(w / 2 - area.minX), centreY = Float(area.height - (h * 2.1 - area.minY))
        for pass in 1...passes {
            let shrink = Float(pow(reach, -1 / pow(2, Double(pass))))
            /// Where a pixel of the grown copy comes from: the pixel before it, and how far past that.
            func source(_ index: Int, _ centre: Float) -> (Int, Float) {
                let at = centre + (Float(index) + 0.5 - centre) * shrink - 0.5, whole = at.rounded(.down)
                return (Int(whole), at - whole)
            }
            let across = (0..<columns).map { source($0, centreX) }
            current.withUnsafeBufferPointer { old in
                next.withUnsafeMutableBufferPointer { new in
                    for row in 0..<rows {
                        let (top, down) = source(row, centreY), start = row * columns
                        for column in 0..<columns {
                            let (left, right) = across[column]
                            var grown: Float = 0
                            if top >= 0, top + 1 < rows, left >= 0, left + 1 < columns {
                                let i = top * columns + left
                                let upper = old[i] + (old[i + 1] - old[i]) * right
                                let lower = old[i + columns] + (old[i + columns + 1] - old[i + columns]) * right
                                grown = upper + (lower - upper) * down
                            }
                            new[start + column] = (old[start + column] + grown) / 2
                        }
                    }
                }
            }
            swap(&current, &next)
        }
        let text = CGColor(srgbRed: Palette.text.red, green: Palette.text.green, blue: Palette.text.blue, alpha: 1)
        guard let parts = text.converted(to: space, intent: .defaultIntent, options: nil)?.components, parts.count == 4 else { return nil }
        let color = [parts[2], parts[1], parts[0], 1].map { Float($0) }
        for i in current.indices { for channel in 0..<4 { bytes[i * 4 + channel] = UInt8(min(current[i] * color[channel] + 0.5, 255)) } }
        guard let data = CGDataProvider(data: Data(bytes) as CFData),
              let result = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: space,
                                   bitmapInfo: CGBitmapInfo(rawValue: info), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return (result, area)
    }
}

/// One line of text that fits a width: it shrinks first, and is cut with an ellipsis only below `smallest`.
struct Lettering {
    let line: CTLine
    let shrink: CGFloat
    /// In points, after shrinking.
    let width: CGFloat, ascent: CGFloat, descent: CGFloat
    let size: CGFloat
    let isCut: Bool

    /// `smallest` is a fraction of `size`. Words keep the default and are never cut.
    init(_ string: String, size: CGFloat, weight: NSFont.Weight, widest: CGFloat, smallest: CGFloat = 0) {
        let color = CGColor(srgbRed: Palette.text.red, green: Palette.text.green, blue: Palette.text.blue, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .kern: -size * 0.02, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        var (up, down, gap) = (CGFloat(0), CGFloat(0), CGFloat(0))
        let natural = CTLineGetTypographicBounds(whole, &up, &down, &gap)
        let shrink = natural > widest ? max(widest / natural, smallest) : 1
        var line = whole
        if natural * shrink > widest + 0.5 {
            let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            line = CTLineCreateTruncatedLine(whole, widest / shrink, .end, dots) ?? whole
        }
        isCut = line !== whole
        (self.line, self.shrink, self.size) = (line, shrink, size)
        (width, ascent, descent) = (min(CTLineGetTypographicBounds(line, nil, nil, nil) * shrink, widest), up * shrink, down * shrink)
    }

    /// A picture with room around the text for its glow and for marks above and below the line.
    func draw(scale: CGFloat, space: CGColorSpace, glow: CGColor? = nil, margin: CGFloat = 4) -> (image: CGImage, size: CGSize)? {
        let full = CGSize(width: ceil(width) + 2 + 2 * margin, height: ceil(ascent + descent) + 2 * margin)
        guard let context = CGContext(data: nil, width: Int(full.width * scale), height: Int(full.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: WordPicture.pixelOrder) else { return nil }
        if let glow = glow?.copy(alpha: 0.7) { context.setShadow(offset: .zero, blur: size * shrink * 0.28 * scale, color: glow) }
        context.scaleBy(x: scale * shrink, y: scale * shrink)
        context.textPosition = CGPoint(x: (margin + 1) / shrink, y: (margin + descent) / shrink)
        CTLineDraw(line, context)
        return context.makeImage().map { ($0, full) }
    }
}
