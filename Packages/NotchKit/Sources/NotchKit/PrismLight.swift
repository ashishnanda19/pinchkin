import DesignSystem
import SwiftUI

/// A band of light split into its colours, like sunlight at the edge of a lens. Shows the loop from `PrismFrames`.
/// It flows while music plays, dims and slows to a drift when paused, and flares on opening and on a new track.
/// The movement is a fixed pattern. It does not follow the sound.
struct PrismLight: View {
    let isOpen: Bool
    let isPlaying: Bool
    let trackID: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flare = 0.0
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var speed: Float {
        if !isOpen || reduceMotion || isLowPower { return 0 }
        return isPlaying ? 1 : 0.35
    }

    var body: some View {
        PrismPlayer(speed: speed)
        .scaleEffect(y: 1 + 0.7 * flare)
        .opacity(isOpen ? (isPlaying ? 0.88 : 0.6) + 0.12 * flare : 0)
        .animation(.easeInOut(duration: 0.4), value: isPlaying)
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: isOpen) { if isOpen { startFlare() } }
        .onChange(of: trackID) { if isOpen { startFlare() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func startFlare() {
        guard !reduceMotion else { return }
        flare = 1
        withAnimation(.easeOut(duration: 1.1)) { flare = 0 }
    }
}

/// Plays the loop from `PrismFrames`.
/// Core Animation does the playing, outside this process, and blends between frames. SwiftUI's `TimelineView` runs its
/// display loop at 120 Hz whatever interval it is given, which cost 8 to 18% CPU for the same picture.
private struct PrismPlayer: NSViewRepresentable {
    let speed: Float

    func makeNSView(context: Context) -> PlayerView {
        let view = PlayerView()
        Task { view.frames = await PrismFrames.shared.value }
        return view
    }

    func updateNSView(_ view: PlayerView, context: Context) { view.speed = speed }

    final class PlayerView: NSView {
        private let light = CALayer()

        var frames: [CGImage] = [] {
            didSet { install() }
        }

        var speed: Float = 0 {
            didSet { if speed != oldValue { applySpeed() } }
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            light.contentsGravity = .resize
            light.speed = 0
            layer?.addSublayer(light)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("PlayerView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            light.frame = bounds
            CATransaction.commit()
        }

        /// Layers lose their animations when the view leaves a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { install() }
        }

        private func install() {
            guard let first = frames.first else { return }
            light.contents = first
            let play = CAKeyframeAnimation(keyPath: "contents")
            play.values = frames + [first]
            play.duration = PrismFrames.loop
            play.repeatCount = .infinity
            play.calculationMode = .linear
            // A fixed start on the layer's own clock. Zero would mean "now" and restart the wave whenever SwiftUI
            // attaches the view again, which it does on a track change.
            play.beginTime = 0.001
            play.fillMode = .backwards
            light.add(play, forKey: "play")
        }

        /// Changes the speed of the layer's clock without moving it, so the light never jumps.
        private func applySpeed() {
            let now = CACurrentMediaTime()
            let position = light.convertTime(now, from: nil)
            light.speed = speed
            light.timeOffset = position
            light.beginTime = now
        }
    }
}
