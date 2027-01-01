import Core
import Foundation
import Observation
import Shelf

/// Runs the state machine for one screen: turns its effects into timers and publishes the state.
@MainActor
@Observable
final class NotchController {
    struct Delays {
        var leave: Duration = .milliseconds(400)
        var pausedIdle: Duration = .seconds(10)
    }

    private(set) var state = NotchState.idle
    /// Music keeps its place at the closed notch for a moment after it was paused.
    private(set) var showsMusic = false
    /// Where the current drag would land.
    var dropSpot: ShelfDropSpot?
    /// Where the drag is, from the top left of the files tab.
    var dragPoint: CGPoint?

    @ObservationIgnored var onStateChange: ((NotchState) -> Void)?
    @ObservationIgnored private var machine = NotchStateMachine()
    @ObservationIgnored private var timers: [NotchStateMachine.Timer: Task<Void, Never>] = [:]
    @ObservationIgnored private var pointerInside = false
    @ObservationIgnored private let hoverDelay: () -> Duration
    @ObservationIgnored private let delays: Delays

    init(hoverDelay: @escaping () -> Duration, delays: Delays = Delays()) {
        self.hoverDelay = hoverDelay
        self.delays = delays
    }

    func handle(_ event: NotchStateMachine.Event) {
        let old = machine.state
        for effect in machine.handle(event) {
            switch effect {
            case .start(let timer): start(timer)
            case .cancel(let timer): timers.removeValue(forKey: timer)?.cancel()
            }
        }
        if showsMusic != machine.showsMusic { showsMusic = machine.showsMusic }
        guard machine.state != old else { return }
        state = machine.state
        Log.notch.debug("state: \(old.rawValue, privacy: .public) -> \(self.state.rawValue, privacy: .public)")
        onStateChange?(state)
    }

    /// Safe to call repeatedly; only a real change reaches the state machine.
    func setPointerInside(_ inside: Bool) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        handle(inside ? .pointerEntered : .pointerExited)
    }

    func update(with snapshot: PlaybackSnapshot) {
        handle(.playback(snapshot.track == nil ? .none : snapshot.isPlaying ? .playing : .paused))
    }

    func invalidate() {
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        onStateChange = nil
    }

    private func start(_ timer: NotchStateMachine.Timer) {
        timers[timer]?.cancel()
        let delay = switch timer {
        case .hover: hoverDelay()
        case .leave: delays.leave
        case .pausedIdle: delays.pausedIdle
        }
        timers[timer] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.timers[timer] = nil
            self?.handle(.timerFired(timer))
        }
    }
}
