import Foundation

public enum NotchState: String, CaseIterable, Sendable {
    case hidden, idle, peek, notice, expanded, dropTarget
}

/// The rules for one notch panel. It holds no timers and draws nothing: callers feed it events and run the effects.
public struct NotchStateMachine: Equatable, Sendable {
    public enum Playback: Sendable { case none, playing, paused }

    public enum Timer: CaseIterable, Sendable {
        /// The pointer must rest on the notch before it opens.
        case hover
        /// The pointer must stay away before the open panel closes.
        case leave
        /// Music must stay paused before the peek wings go away.
        case pausedIdle
    }

    public enum Event: Equatable, Sendable {
        case playback(Playback)
        case pointerEntered, pointerExited
        /// The user is holding a control inside the panel, such as the seek bar.
        case controlDrag(Bool)
        case fileDragEntered, fileDragExited, fileDropped
        /// The panel was opened from the menu, for the keyboard or VoiceOver. It stays open until it loses the keyboard.
        case keyboard(Bool)
        /// Something other than music shows at the closed notch: a price, the weather, a conversion.
        case glance(Bool)
        /// A notification shows below the closed notch, or has gone.
        case notice(Bool)
        /// A coding agent waits for an answer. The panel opens by itself and stays open until this is over.
        case attention(Bool)
        /// Escape.
        case dismissed
        case hide(Bool)
        case timerFired(Timer)
    }

    public enum Effect: Equatable, Sendable {
        case start(Timer), cancel(Timer)
    }

    public private(set) var state = NotchState.idle
    private var playback = Playback.none
    public private(set) var showsMusic = false
    private var pointerInside = false
    private var controlDragging = false
    private var hasKeyboard = false
    private var hasGlance = false
    private var hasNotice = false
    private var wantsAttention = false

    public init() {}

    private var resting: NotchState { hasNotice ? .notice : showsMusic || hasGlance ? .peek : .idle }
    private var isResting: Bool { [.idle, .peek, .notice].contains(state) }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .playback(let new):
            guard new != playback else { return [] }
            playback = new
            var effects: [Effect] = []
            switch new {
            case .playing:
                showsMusic = true
                effects = [.cancel(.pausedIdle)]
            case .paused:
                if showsMusic { effects = [.start(.pausedIdle)] }
            case .none:
                showsMusic = false
                effects = [.cancel(.pausedIdle)]
            }
            if isResting { state = resting }
            return effects

        case .pointerEntered:
            pointerInside = true
            // A notice is there to be clicked. Opening the panel would take it away from under the pointer.
            if state == .notice { return [] }
            if isResting { return [.start(.hover)] }
            return state == .expanded ? [.cancel(.leave)] : []

        case .pointerExited:
            pointerInside = false
            if isResting { return [.cancel(.hover)] }
            return leaveIfAway()

        case .controlDrag(let active):
            controlDragging = active
            return active ? [.cancel(.leave)] : leaveIfAway()

        case .keyboard(let active):
            guard state != .hidden, active != hasKeyboard else { return [] }
            hasKeyboard = active
            guard active else { return leaveIfAway() }
            if isResting { state = .expanded }
            return [.cancel(.hover), .cancel(.leave)]

        case .glance(let shows):
            hasGlance = shows
            if isResting { state = resting }
            return []

        case .notice(let shows):
            guard shows != hasNotice else { return [] }
            hasNotice = shows
            guard isResting else { return [] }
            state = resting
            return shows ? [.cancel(.hover)] : pointerInside ? [.start(.hover)] : []

        case .attention(let wants):
            guard state != .hidden, wants != wantsAttention else { return [] }
            wantsAttention = wants
            guard wants else { return leaveIfAway() }
            if isResting { state = .expanded }
            return [.cancel(.hover), .cancel(.leave)]

        case .dismissed:
            (hasKeyboard, wantsAttention) = (false, false)
            guard state == .expanded, !controlDragging else { return [] }
            state = resting
            return [.cancel(.leave)]

        case .fileDragEntered:
            guard state != .hidden else { return [] }
            state = .dropTarget
            return [.cancel(.hover), .cancel(.leave)]

        case .fileDragExited, .fileDropped:
            guard state == .dropTarget else { return [] }
            state = .expanded
            return leaveIfAway()

        case .hide(true):
            state = .hidden
            (controlDragging, hasKeyboard, wantsAttention) = (false, false, false)
            return [.cancel(.hover), .cancel(.leave)]

        case .hide(false):
            guard state == .hidden else { return [] }
            state = resting
            return pointerInside ? [.start(.hover)] : []

        case .timerFired(.hover):
            if isResting, state != .notice, pointerInside { state = .expanded }
            return []

        case .timerFired(.leave):
            if canLeave { state = resting }
            return []

        case .timerFired(.pausedIdle):
            guard playback == .paused else { return [] }
            showsMusic = false
            if isResting { state = resting }
            return []
        }
    }

    private func leaveIfAway() -> [Effect] {
        canLeave ? [.start(.leave)] : []
    }

    private var canLeave: Bool { state == .expanded && !pointerInside && !controlDragging && !hasKeyboard && !wantsAttention }
}
