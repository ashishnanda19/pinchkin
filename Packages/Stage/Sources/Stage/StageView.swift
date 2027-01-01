import AppKit
import Core
import DesignSystem
import QuartzCore

/// The whole scene for one screen. Draws only while `isRunning`.
@MainActor
final class StageView: NSView {
    struct Content {
        var artwork: CGImage?
        var artist: String?
        var title: String?
        var words: [StageWord] = []
        var colors = StageColors.dusk
    }

    var isRunning = false {
        didSet { if isRunning != oldValue { runningChanged() } }
    }
    /// Reduce Motion or Low Power Mode: no drift, words only fade.
    var isCalm = false {
        didSet { if isCalm != oldValue { calmChanged() } }
    }
    /// The user's choices.
    struct Options: Equatable {
        var glow = 1.0
        var showsPoster = true
        var showsWords = true
    }

    var options = Options() {
        didSet {
            guard options != oldValue else { return }
            if options.showsPoster != oldValue.showsPoster || options.showsWords != oldValue.showsWords { needsLayout = true }
            draw()
        }
    }
    /// Shows the clock and the user, lets the password field through while someone types, and words stay in place.
    var isOnLockScreen = false {
        didSet {
            guard isOnLockScreen != oldValue else { return }
            showWords()
            clock?.invalidate()
            clock = nil
            login = isOnLockScreen ? .current() : nil
            layer?.backgroundColor = isOnLockScreen ? .clear : .black
            metal.isOpaque = !isOnLockScreen
            (isFieldOpen, raisedAt, fieldChangedAt) = (false, CACurrentMediaTime(), -10)
            if isOnLockScreen {
                // On every full minute.
                let next = Date(timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 + 60)
                let clock = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.drawClock() } }
                RunLoop.main.add(clock, forMode: .common)
                self.clock = clock
            }
            needsLayout = true
        }
    }
    /// Asked for on every step, to prepare the words that come next.
    var position: () -> TimeInterval = { 0 }
    /// Asked for on every step on the lock screen.
    var sinceInput: () -> TimeInterval = { .infinity }
    /// The real password field shows in the place of the name.
    private(set) var isFieldOpen = false

    private let light: StageLight
    private let notch: CGSize
    private let metal = CAMetalLayer()
    private let poster = CALayer(), cover = CALayer(), artist = CALayer(), title = CALayer()
    private let note = CALayer(), words = WordLayers()
    private let time = CALayer(), date = CALayer()
    private let person = CALayer(), name = CALayer(), hint = CALayer()
    /// A fine line around the password field.
    private let field = CALayer()
    private var login: LockLogin?
    private var raisedAt = 0.0, fieldChangedAt = -10.0
    private var clock: Timer?
    private var content = Content()
    private var link: CADisplayLink?
    private(set) var steps = 0
    private let epoch = CACurrentMediaTime()
    private var oldColors = StageColors.dusk
    private var changedAt = -10.0
    /// nil if the shader could not be built. Covers then fade.
    private let dissolve: PosterDissolve?
    /// A change of covers that is under way.
    private var melting: (layer: CAMetalLayer, old: any MTLTexture, new: any MTLTexture, start: TimeInterval)?

    static let picturesPerSecond: Float = 30
    static let changeLength: TimeInterval = 0.9
    static let fieldLength: TimeInterval = 0.2

    init(frame: CGRect, notch: CGSize, light: StageLight) {
        (self.notch, self.light) = (notch, light)
        do { dissolve = try PosterDissolve(light: light) } catch {
            dissolve = nil
            Log.stage.error("covers will fade: \(error.localizedDescription, privacy: .public)")
        }
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        metal.device = light.device
        metal.pixelFormat = StageLight.pixelFormat
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        cover.cornerRadius = PosterDissolve.corner
        cover.cornerCurve = .continuous
        cover.masksToBounds = true
        cover.contentsGravity = .resizeAspectFill
        (poster.shadowOpacity, poster.shadowRadius, poster.shadowOffset) = (0.55, 34, CGSize(width: 0, height: -18))
        poster.addSublayer(cover)
        poster.addSublayer(note)
        for text in [artist, title] { text.anchorPoint = .zero }
        person.masksToBounds = true
        person.contentsGravity = .resizeAspectFill
        hint.opacity = 0.72
        field.opacity = 0
        field.borderColor = CGColor(srgbRed: Palette.text.red, green: Palette.text.green, blue: Palette.text.blue, alpha: 0.35)
        field.borderWidth = 1.5
        [metal, poster, artist, title, time, date, person, name, hint, field, words.root].forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("StageView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var place: StageLayout { StageLayout(size: bounds.size, showsPoster: options.showsPoster, showsWords: options.showsWords) }
    private var space: CGColorSpace {
        guard let space = window?.colorSpace?.cgColorSpace, space.model == .rgb, space.supportsOutput else { return WordPicture.sRGB }
        return space
    }

    override func layout() {
        super.layout()
        endMelting()
        let place = self.place
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [poster, artist, title] { layer.isHidden = !options.showsPoster }
        metal.frame = bounds
        // One pixel per point is enough for soft light and costs a quarter of full resolution.
        metal.contentsScale = 1
        metal.drawableSize = bounds.size
        poster.bounds = CGRect(origin: .zero, size: place.poster.size)
        poster.position = CGPoint(x: place.poster.midX, y: place.poster.midY)
        poster.transform = CATransform3DMakeRotation(Self.tilt, 0, 0, 1)
        poster.shadowPath = CGPath(roundedRect: poster.bounds, cornerWidth: 16, cornerHeight: 16, transform: nil)
        cover.frame = poster.bounds
        // Stands in for the cover when a track has none.
        let symbol = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: place.poster.width * 0.3, weight: .medium).applying(.init(paletteColors: [.white.withAlphaComponent(0.35)])))
        note.contents = symbol?.layerContents(forContentsScale: scale)
        note.contentsScale = scale
        note.contentsGravity = .center
        note.frame = poster.bounds
        note.isHidden = content.artwork != nil
        words.root.position = place.focus
        CATransaction.commit()
        words.layOut(height: bounds.height, widest: place.widestWord, scale: scale, space: space)
        drawText()
        drawClock()
        drawLogin()
        draw()
    }

    func show(_ new: Content) {
        let old = content
        content = new
        if new.colors != old.colors {
            // A quick second change starts from the colours on screen, so skipping does not queue anything.
            oldColors = oldColors.mixed(with: old.colors, changeProgress)
            changedAt = CACurrentMediaTime()
        }
        showWords()
        if new.artwork !== old.artwork {
            if !startMelting(from: old.artwork, to: new.artwork) { fade(cover) }
            cover.contents = new.artwork
            note.isHidden = new.artwork != nil
            cover.backgroundColor = Palette.surface.color.cgColor
        }
        if new.artist != old.artist || new.title != old.title { drawText() }
        draw()
    }

    func sync(position: TimeInterval, rate: Double) { words.sync(position: position, rate: rate) }

    /// After moving to another window, which drops the running animations of the layers.
    func restart() {
        for (layer, _, _) in depths { layer.removeAllAnimations() }
        needsLayout = true
    }

    private var changeProgress: Float { Float(min(max((CACurrentMediaTime() - changedAt) / Self.changeLength, 0), 1)) }

    private func drawText() {
        guard bounds.width > 0 else { return }
        let place = self.place
        // The artist is the large line. Without one the title takes its place.
        let lines = [(artist, content.artist ?? content.title, 0.042, NSFont.Weight.bold, place.artist, Float(1)),
                     (title, content.artist == nil ? nil : content.title, 0.021, .medium, place.title, Float(0.72))]
        for (layer, string, size, weight, origin, opacity) in lines {
            let picture = string.flatMap { Lettering($0, size: bounds.height * size, weight: weight, widest: place.textWidth, smallest: 0.55).draw(scale: scale, space: space) }
            fade(layer)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = picture?.image
            layer.bounds = CGRect(origin: .zero, size: picture?.size ?? .zero)
            layer.position = origin
            layer.opacity = opacity
            CATransaction.commit()
        }
    }

    private func drawClock() {
        guard bounds.width > 0 else { return }
        let places = LockPlaces(size: bounds.size), now = Date.now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        write(isOnLockScreen ? LockPlaces.time(now) : nil, places.time, .medium, on: time)
        write(isOnLockScreen ? LockPlaces.date(now) : nil, places.date, .semibold, on: date)
        CATransaction.commit()
    }

    private func drawLogin() {
        guard bounds.width > 0 else { return }
        let places = LockPlaces(size: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        person.isHidden = login?.picture == nil
        person.contents = login?.picture
        person.frame = places.picture
        person.cornerRadius = places.picture.width / 2
        write(login?.name, places.name, .semibold, on: name)
        write(login?.hint, places.hint, .medium, on: hint)
        (name.opacity, field.opacity) = isFieldOpen ? (0, 1) : (1, 0)
        field.frame = places.field.insetBy(dx: -0.5, dy: -0.5)
        field.cornerRadius = field.bounds.height / 2
        CATransaction.commit()
    }

    private func followInput() {
        let isOpen = LockTyping.isOpen(since: sinceInput(), shown: CACurrentMediaTime() - raisedAt)
        guard isOpen != isFieldOpen else { return }
        (isFieldOpen, fieldChangedAt) = (isOpen, CACurrentMediaTime())
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.fieldLength)
        (name.opacity, field.opacity) = isOpen ? (0, 1) : (1, 0)
        CATransaction.commit()
    }

    private func write(_ string: String?, _ line: LockPlaces.Line, _ weight: NSFont.Weight, on layer: CALayer) {
        let picture = string.flatMap { Lettering($0, size: line.size, weight: weight, widest: bounds.width * 0.4, smallest: 0.7).draw(scale: scale, space: space) }
        layer.isHidden = picture == nil
        layer.contents = picture?.image
        layer.bounds = CGRect(origin: .zero, size: picture?.size ?? .zero)
        layer.position = line.middle
    }

    private func showWords() {
        let c = content.colors.first
        words.show(content.words, glow: CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1), isCalm: isCalm, staysUp: isOnLockScreen)
    }

    private func fade(_ layer: CALayer) {
        let change = CATransition()
        change.duration = Self.changeLength
        layer.add(change, forKey: "change")
    }

    private func runningChanged() {
        if isRunning { drift() } else {
            endMelting()
            settle()
        }
        updateLink()
    }

    private func calmChanged() {
        showWords()
        if isCalm { endMelting() }
        if isRunning, !isCalm { drift() } else { settle() }
        updateLink()
        draw()
    }

    // MARK: Depth

    private static let tilt = 3 * Double.pi / 180
    /// What lies in front moves further. The words are not here: their clock is the song's.
    private var depths: [(layer: CALayer, x: CGFloat, y: CGFloat)] { [(poster, 11, 7), (artist, 5, 3), (title, 3.5, 2)] }

    /// The poster tilts and everything drifts slowly, by its depth. Core Animation repeats this outside the process.
    /// Every round starts and ends at rest, so nothing jumps at the start.
    private func drift() {
        guard !isCalm, poster.animation(forKey: "tilt") == nil else { return }
        func loop(_ keyPath: String, _ values: [Any], _ length: TimeInterval, _ layer: CALayer, _ key: String) {
            let loop = CAKeyframeAnimation(keyPath: keyPath)
            (loop.values, loop.duration, loop.repeatCount, loop.isAdditive) = (values, length, .infinity, true)
            loop.calculationMode = .cubic
            loop.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
            layer.add(loop, forKey: key)
        }
        let swing = 0.8 * Double.pi / 180
        loop("transform.rotation.z", [0, swing, 0, -swing, 0], 28, poster, "tilt")
        for (layer, x, y) in depths {
            loop("position", [CGPoint.zero, CGPoint(x: x, y: 0), .zero, CGPoint(x: -x, y: 0), .zero].map { NSValue(point: $0) }, 34, layer, "across")
            loop("position", [CGPoint.zero, CGPoint(x: 0, y: y), .zero, CGPoint(x: 0, y: -y), .zero].map { NSValue(point: $0) }, 23, layer, "along")
        }
    }

    /// Glides back to rest from wherever the drift has got to.
    private func settle() {
        for (layer, _, _) in depths where layer.animation(forKey: "across") != nil {
            let shown = layer.presentation()
            for key in ["tilt", "across", "along"] { layer.removeAnimation(forKey: key) }
            guard let shown else { continue }
            let back = CASpringAnimation(perceptualDuration: 0.9, bounce: 0)
            back.keyPath = "position"
            back.fromValue = NSValue(point: shown.position)
            layer.add(back, forKey: "settle")
            guard layer === poster, let angle = shown.value(forKeyPath: "transform.rotation.z") as? Double else { continue }
            let turn = CASpringAnimation(perceptualDuration: 0.9, bounce: 0)
            turn.keyPath = "transform.rotation.z"
            (turn.fromValue, turn.toValue) = (angle, Self.tilt)
            layer.add(turn, forKey: "straighten")
        }
    }

    // MARK: Change of covers

    /// Returns false when the covers should only fade: with calm movement, and while nothing is drawn.
    private func startMelting(from old: CGImage?, to new: CGImage?) -> Bool {
        guard isRunning, !isCalm, options.showsPoster, let dissolve, poster.bounds.width > 0 else { return false }
        let side = poster.bounds.width, symbol = note.contents.flatMap { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : nil }
        let noteSize = symbol.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) } ?? .zero
        func still(_ image: CGImage?) -> (any MTLTexture)? { dissolve.canvas(of: image, note: symbol, noteSize: noteSize, side: side, scale: scale) }
        // Skipping quickly goes on from what is on screen, so changes never wait for each other.
        guard let from = melting == nil ? still(old) : currentMelt(), let to = still(new) else { return false }
        let layer = melting?.layer ?? CAMetalLayer()
        if melting == nil {
            layer.device = light.device
            layer.pixelFormat = StageLight.pixelFormat
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            (layer.isOpaque, layer.contentsScale) = (false, scale)
            layer.frame = poster.bounds.insetBy(dx: -side * PosterDissolve.margin, dy: -side * PosterDissolve.margin)
            layer.drawableSize = CGSize(width: to.width, height: to.height)
        }
        melting = (layer, from, to, CACurrentMediaTime())
        drawMelting()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.superlayer == nil { poster.addSublayer(layer) }
        (cover.opacity, note.opacity) = (0, 0)
        CATransaction.commit()
        // Liquid throws no square shadow.
        let shadow = CAKeyframeAnimation(keyPath: "shadowOpacity")
        (shadow.values, shadow.keyTimes, shadow.duration) = ([poster.presentation()?.shadowOpacity ?? poster.shadowOpacity, 0.08, 0.08, poster.shadowOpacity], [0, 0.35, 0.6, 1], Self.changeLength)
        poster.add(shadow, forKey: "shadow")
        updateLink()
        return true
    }

    private func melt(_ progress: Double) -> PosterDissolve.Melt {
        let whole = 1 + 2 * PosterDissolve.margin, colors = oldColors.mixed(with: content.colors, changeProgress)
        return .init(side: Float(1 / whole), margin: Float(PosterDissolve.margin / whole), progress: Float(progress), time: Float(CACurrentMediaTime() - epoch),
                     first: SIMD4(colors.first, 1), second: SIMD4(colors.second, 1), third: SIMD4(colors.third, 1))
    }

    /// The picture on screen in the middle of a change, as the start of the next one.
    private func currentMelt() -> (any MTLTexture)? {
        guard let melting, let dissolve, let copy = dissolve.canvas(pixels: melting.new.width) else { return nil }
        guard let commands = dissolve.encode(melt((CACurrentMediaTime() - melting.start) / Self.changeLength), from: melting.old, to: melting.new, into: copy) else { return nil }
        commands.commit()
        return copy
    }

    private func drawMelting() {
        guard let melting, let dissolve else { return }
        let progress = (CACurrentMediaTime() - melting.start) / Self.changeLength
        guard progress < 1 else { return endMelting() }
        guard let drawable = melting.layer.nextDrawable(), let commands = dissolve.encode(melt(progress), from: melting.old, to: melting.new, into: drawable.texture) else { return }
        #if DEBUG
        commands.addCompletedHandler { [light] buffer in light.gpuSeconds.withLock { $0 += buffer.gpuEndTime - buffer.gpuStartTime } }
        #endif
        commands.present(drawable)
        commands.commit()
    }

    /// The new cover itself takes over. It looks the same as the last picture.
    private func endMelting() {
        guard let layer = melting?.layer else { return }
        melting = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeFromSuperlayer()
        (cover.opacity, note.opacity) = (1, 1)
        CATransaction.commit()
        poster.removeAnimation(forKey: "shadow")
        updateLink()
    }

    #if DEBUG
    var gpuSeconds: Double { light.gpuSeconds.withLock { $0 } }
    var isMelting: Bool { melting != nil }
    var isDrifting: Bool { depths.allSatisfy { $0.layer.animation(forKey: "across") != nil } }
    #endif

    private func updateLink() {
        link?.invalidate()
        link = nil
        guard isRunning else { return }
        let link = displayLink(target: self, selector: #selector(step))
        // Calm still needs an occasional step, to prepare words and finish a colour change.
        let rate = isCalm ? 5 : melting == nil ? Self.picturesPerSecond : 2 * Self.picturesPerSecond
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step() {
        steps += 1
        let now = CACurrentMediaTime()
        if isOnLockScreen { followInput() }
        if melting != nil {
            drawMelting()
            // The link runs twice as fast meanwhile; the light behind keeps its pace.
            guard steps.isMultiple(of: 2) else { return }
        }
        if isCalm || steps.isMultiple(of: 15) { words.refill(at: position()) }
        if !isCalm || changeProgress < 1 || now - fieldChangedAt < 0.6 { draw() }
    }

    private func draw() {
        // The layer has no size before the first layout, and asking it for a picture then fails.
        guard metal.drawableSize.width > 0, let drawable = metal.nextDrawable() else { return }
        let now = CACurrentMediaTime(), colors = oldColors.mixed(with: content.colors, changeProgress)
        var scene = StageLight.Scene()
        scene.size = SIMD2(Float(bounds.width), Float(bounds.height))
        scene.notch = SIMD2(Float(notch.width), Float(notch.height))
        (scene.first, scene.second, scene.third) = (SIMD4(colors.first, 1), SIMD4(colors.second, 1), SIMD4(colors.third, 1))
        // Starts at a scene that looks good standing still, for calm mode.
        scene.time = isCalm ? 20 : Float(now - epoch) + 20
        scene.surge = isCalm ? 0 : pow(1 - changeProgress, 2)
        scene.glow = Float(options.glow)
        let place = self.place
        if options.showsWords { scene.words = StageLight.area(place.words(in: bounds.size), in: bounds.size) }
        if options.showsPoster { scene.names = StageLight.area(place.names(in: bounds.size), in: bounds.size) }
        if isOnLockScreen {
            let places = LockPlaces(size: bounds.size)
            let progress = Float(min(max((now - fieldChangedAt) / Self.fieldLength, 0), 1))
            (scene.open, scene.field) = (isFieldOpen ? progress : 1 - progress, StageLight.area(places.field, in: bounds.size))
            (scene.clock, scene.login) = (StageLight.area(places.clock, in: bounds.size), StageLight.area(places.login, in: bounds.size))
        }
        guard let commands = light.encode(scene, into: drawable.texture) else { return }
        #if DEBUG
        commands.addCompletedHandler { [light] buffer in light.gpuSeconds.withLock { $0 += buffer.gpuEndTime - buffer.gpuStartTime } }
        #endif
        commands.present(drawable)
        commands.commit()
    }
}
