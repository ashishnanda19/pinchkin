import AppKit
import QuartzCore
import QuickLookThumbnailing

/// What one sees when something comes or goes by AirDrop: light gathers at the edge of the screen, a bubble of light bursts out
/// of it and runs over the screen, and the pictures come in through it, or leave through it.
/// A window of its own that lets every click through, and that is gone after two seconds.
@MainActor
public final class ArrivalLight {
    private var window: NSWindow?
    private var wave: WaveView?
    private var ending: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    /// What has to happen even when the next one pushes this one aside: files that came must end in the tray.
    private var landing: (() -> Void)?

    public init() {}

    /// When the first picture has reached its place, or has left the screen.
    nonisolated static let landed = 1.72, left = 0.84
    /// More would only hide each other.
    nonisolated static let most = 3
    private nonisolated static let longest: CGFloat = 190

    private enum Way { case coming, going }

    /// Files have come. `land` is called when the first picture reaches `place`, in screen coordinates.
    /// `bends` also takes one picture of the screen, if macOS allows that, so that the light can bend it.
    public func play(_ pictures: [CGImage], to place: CGPoint, bends: Bool = false, land: @escaping () -> Void) { begin(pictures, at: place, .coming, bends: bends, land: land) }

    /// Files have gone, from `place`.
    public func send(_ pictures: [CGImage], from place: CGPoint, bends: Bool = false) { begin(pictures, at: place, .going, bends: bends) {} }

    /// Getting the shader ready takes a moment, which would otherwise come right before the first light.
    public func prepare() { _ = WaveRenderer.shared }

    private func begin(_ pictures: [CGImage], at place: CGPoint, _ way: Way, bends: Bool, land: @escaping () -> Void) {
        close()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(place) }) ?? NSScreen.main, !pictures.isEmpty, let renderer = WaveRenderer.shared,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return land() }
        landing = land
        starting = Task { [weak self] in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            let back = if bends, let number { await ScreenPicture.take(of: number, scale: screen.backingScaleFactor) } else { nil as ScreenPicture? }
            guard !Task.isCancelled else { return }
            self?.show(Array(pictures.prefix(Self.most)), on: screen, at: place, way, renderer: renderer, back: back)
        }
    }

    private func show(_ pictures: [CGImage], on screen: NSScreen, at place: CGPoint, _ way: Way, renderer: WaveRenderer, back: ScreenPicture?) {
        let size = screen.frame.size, here = CGPoint(x: place.x - screen.frame.minX, y: place.y - screen.frame.minY)
        // Files come from the side where they end, and go to the right, where the tray is when nobody has moved it.
        let isRight = way == .going || here.x > size.width / 2
        let door = CGPoint(x: isRight ? size.width : 0, y: min(max(way == .coming ? here.y : size.height / 2, size.height * 0.38), size.height * 0.62))
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        (window.backgroundColor, window.isOpaque, window.hasShadow) = (.clear, false, false)
        (window.ignoresMouseEvents, window.isReleasedWhenClosed, window.animationBehavior) = (true, false, .none)
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.title = "Arrival"
        window.setAccessibilityElement(false)
        let wave = WaveView(renderer: renderer, size: size, scale: screen.backingScaleFactor, source: CGPoint(x: door.x, y: size.height - door.y), picture: back)
        let cards = NSView(frame: wave.bounds)
        cards.wantsLayer = true
        wave.addSubview(cards)
        window.contentView = wave
        if let layer = cards.layer { Self.build(pictures, in: layer, scale: screen.backingScaleFactor, door: door, place: here, inward: isRight ? -1 : 1, way) }
        window.orderFrontRegardless()
        wave.play()
        (self.window, self.wave) = (window, wave)
        let land = way == .coming ? Self.landed : Self.left
        ending = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(land))) != nil else { return }
            self?.finish()
            guard (try? await Task.sleep(for: .seconds(WaveMoment.length - land))) != nil else { return }
            self?.close()
        }
    }

    private func finish() {
        let land = landing
        landing = nil
        land?()
    }

    /// What the Finder would show for a file, large enough for the way across the screen.
    public static func picture(of file: URL) async -> CGImage? {
        let wish = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: longest, height: longest), scale: 2, representationTypes: .thumbnail)
        if let picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: wish) { return picture.cgImage }
        var all = CGRect(x: 0, y: 0, width: longest, height: longest)
        return NSWorkspace.shared.icon(forFile: file.path(percentEncoded: false)).cgImage(forProposedRect: &all, context: nil, hints: nil)
    }

    public func close() {
        starting?.cancel()
        ending?.cancel()
        (starting, ending) = (nil, nil)
        wave?.stop()
        window?.orderOut(nil)
        (wave, window) = (nil, nil)
        finish()
    }

    #if DEBUG
    // For the probe only.
    public var isPlaying: Bool { window != nil }
    public var drawn: Int { wave?.pictures ?? 0 }
    #endif

    // MARK: Pictures

    /// Coming: in through the edge, a moment of rest, and then small into its place. Going: the same the other way round.
    private static func build(_ pictures: [CGImage], in root: CALayer, scale: CGFloat, door: CGPoint, place: CGPoint, inward: CGFloat, _ way: Way) {
        let now = CACurrentMediaTime()
        for (index, picture) in pictures.enumerated().reversed() {
            let ratio = CGFloat(picture.width) / CGFloat(max(picture.height, 1)), late = Double(index) * 0.07
            let size = ratio > 1 ? CGSize(width: longest, height: max(longest / ratio, 60)) : CGSize(width: max(longest * ratio, 60), height: longest)
            let card = CALayer(), shadow = CALayer()
            (shadow.bounds, card.frame) = (CGRect(origin: .zero, size: size), CGRect(origin: .zero, size: size))
            (card.contents, card.contentsGravity, card.contentsScale, card.cornerRadius, card.cornerCurve, card.masksToBounds) = (picture, .resizeAspectFill, scale, 12, .continuous, true)
            (shadow.shadowColor, shadow.shadowRadius, shadow.shadowOpacity, shadow.shadowOffset) = (CGColor(gray: 0, alpha: 1), 20, 0.4, CGSize(width: 0, height: -8))
            shadow.shadowPath = CGPath(roundedRect: shadow.bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
            shadow.addSublayer(card)
            root.addSublayer(shadow)

            let outside = CGPoint(x: door.x - inward * (size.width / 2 + 50), y: door.y)
            let rest = CGPoint(x: door.x + inward * (210 + CGFloat(index) * 38), y: door.y - CGFloat(index) * 24)
            let turn = -0.07 * Double(index)
            let out = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1), into = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.8, 0.3), even = CAMediaTimingFunction(name: .linear)
            // Each: seconds, then place, size, turn and opacity, and how it moves to the next one.
            let keys: [(time: Double, place: CGPoint, scale: Double, turn: Double, opacity: Double, next: CAMediaTimingFunction)] = way == .coming
                ? [(0.5 + late, outside, 1, 0, 1, out), (1.1 + late, rest, 1, turn, 1, even), (1.34 + late, rest, 1, turn, 1, into), (landed + late, place, 0.3, 0, 1, even), (landed + late + 0.1, place, 0.22, 0, 0, even)]
                : [(0.02 + late, place, 0.15, 0, 0, out), (0.42 + late, rest, 1, turn, 1, even), (0.54 + late, rest, 1, turn, 1, into), (left + late, outside, 1, 0, 1, even)]
            let begin = keys[0].time, whole = keys[keys.count - 1].time - begin
            func play(_ key: String, _ values: [Any]) {
                let move = CAKeyframeAnimation(keyPath: key)
                (move.values, move.keyTimes, move.timingFunctions) = (values, keys.map { NSNumber(value: ($0.time - begin) / whole) }, keys.dropLast().map(\.next))
                (move.beginTime, move.duration, move.fillMode, move.isRemovedOnCompletion) = (now + begin, whole, .both, false)
                shadow.add(move, forKey: key)
            }
            play("position", keys.map { NSValue(point: $0.place) })
            play("transform.scale", keys.map(\.scale))
            play("transform.rotation.z", keys.map(\.turn))
            play("opacity", keys.map(\.opacity))
        }
    }
}
