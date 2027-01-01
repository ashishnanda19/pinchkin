import Testing
@testable import NotchKit

private func machine(_ events: NotchStateMachine.Event...) -> NotchStateMachine {
    var m = NotchStateMachine()
    for e in events { _ = m.handle(e) }
    return m
}

/// Event sequences that reach each state.
private let idle = machine()
private let peek = machine(.playback(.playing))
private let expandedFromIdle = machine(.pointerEntered, .timerFired(.hover))
private let expandedWithMusic = machine(.playback(.playing), .pointerEntered, .timerFired(.hover))
private let dropTarget = machine(.fileDragEntered)
private let hidden = machine(.hide(true))

private func expect(_ start: NotchStateMachine, _ event: NotchStateMachine.Event, _ state: NotchState,
                    _ effects: [NotchStateMachine.Effect] = [], sourceLocation: SourceLocation = #_sourceLocation) {
    var m = start
    let result = m.handle(event)
    #expect(m.state == state, sourceLocation: sourceLocation)
    #expect(result == effects, sourceLocation: sourceLocation)
}

@Suite struct StateMachineTests {
    @Test func setupsReachTheirStates() {
        #expect(idle.state == .idle)
        #expect(peek.state == .peek)
        #expect(expandedFromIdle.state == .expanded)
        #expect(expandedWithMusic.state == .expanded)
        #expect(dropTarget.state == .dropTarget)
        #expect(hidden.state == .hidden)
    }

    // MARK: Spec table

    @Test func musicStartsPeek() { expect(idle, .playback(.playing), .peek, [.cancel(.pausedIdle)]) }

    @Test func restingPointerExpands() {
        for start in [idle, peek] {
            expect(start, .pointerEntered, start.state, [.start(.hover)])
            var m = start
            _ = m.handle(.pointerEntered)
            expect(m, .timerFired(.hover), .expanded)
        }
    }

    @Test func pointerAwayReturnsToPeekOrIdle() {
        for (start, end) in [(expandedFromIdle, NotchState.idle), (expandedWithMusic, .peek)] {
            expect(start, .pointerExited, .expanded, [.start(.leave)])
            var m = start
            _ = m.handle(.pointerExited)
            expect(m, .timerFired(.leave), end)
        }
    }

    @Test func theMenuOpensItWithoutThePointer() {
        for start in [idle, peek] {
            expect(start, .keyboard(true), .expanded, [.cancel(.hover), .cancel(.leave)])
            var m = start
            _ = m.handle(.keyboard(true))
            // The pointer passes by, and must not close it.
            _ = m.handle(.pointerEntered)
            expect(m, .pointerExited, .expanded)
            _ = m.handle(.pointerExited)
            expect(m, .timerFired(.leave), .expanded)
            expect(m, .dismissed, start.state, [.cancel(.leave)])
            // Another window took the keyboard.
            expect(m, .keyboard(false), .expanded, [.start(.leave)])
        }
        expect(hidden, .keyboard(true), .hidden)
    }

    @Test func losingTheKeyboardKeepsItOpenUnderThePointer() {
        let m = machine(.keyboard(true), .pointerEntered)
        expect(m, .keyboard(false), .expanded)
        expect(m, .dismissed, .idle, [.cancel(.leave)])
    }

    @Test func fileDragOpensDropTargetFromAnyVisibleState() {
        for start in [idle, peek, expandedFromIdle, expandedWithMusic, dropTarget] {
            expect(start, .fileDragEntered, .dropTarget, [.cancel(.hover), .cancel(.leave)])
        }
        expect(hidden, .fileDragEntered, .hidden)
    }

    @Test func dropOrDragExitExpandsThenTimesOut() {
        for event in [NotchStateMachine.Event.fileDropped, .fileDragExited] {
            expect(dropTarget, event, .expanded, [.start(.leave)])
            var m = dropTarget
            _ = m.handle(event)
            expect(m, .timerFired(.leave), .idle)
        }
    }

    @Test func longPauseEndsPeek() {
        expect(peek, .playback(.paused), .peek, [.start(.pausedIdle)])
        expect(machine(.playback(.playing), .playback(.paused)), .timerFired(.pausedIdle), .idle)
    }

    @Test func hidingWorksFromEveryState() {
        for start in [idle, peek, expandedFromIdle, expandedWithMusic, dropTarget, hidden] {
            expect(start, .hide(true), .hidden, [.cancel(.hover), .cancel(.leave)])
        }
    }

    // MARK: Cases between the rows

    @Test func quickPassDoesNotExpand() {
        expect(machine(.pointerEntered), .pointerExited, .idle, [.cancel(.hover)])
        expect(machine(.pointerEntered, .pointerExited), .timerFired(.hover), .idle)
    }

    @Test func returningPointerKeepsPanelOpen() {
        let leaving = machine(.pointerEntered, .timerFired(.hover), .pointerExited)
        expect(leaving, .pointerEntered, .expanded, [.cancel(.leave)])
        var m = leaving
        _ = m.handle(.pointerEntered)
        expect(m, .timerFired(.leave), .expanded)
    }

    @Test func holdingAControlKeepsPanelOpen() {
        var m = expandedWithMusic
        #expect(m.handle(.controlDrag(true)) == [.cancel(.leave)])
        #expect(m.handle(.pointerExited) == [])
        expect(m, .timerFired(.leave), .expanded)
        expect(m, .controlDrag(false), .expanded, [.start(.leave)])
    }

    @Test func releasingAControlInsideKeepsPanelOpen() {
        var m = expandedWithMusic
        _ = m.handle(.controlDrag(true))
        expect(m, .controlDrag(false), .expanded)
    }

    @Test func dropWithPointerInsideHasNoTimeout() {
        var m = expandedWithMusic
        _ = m.handle(.fileDragEntered)
        expect(m, .fileDropped, .expanded)
    }

    @Test func dropEventsOutsideDropTargetAreIgnored() {
        expect(idle, .fileDropped, .idle)
        expect(peek, .fileDragExited, .peek)
    }

    @Test func resumingBeforeTheTimeoutKeepsPeek() {
        let m = machine(.playback(.playing), .playback(.paused), .playback(.playing))
        expect(m, .timerFired(.pausedIdle), .peek)
    }

    @Test func repeatedPlaybackDoesNotRestartTheTimer() {
        expect(machine(.playback(.playing), .playback(.paused)), .playback(.paused), .peek)
    }

    @Test func launchingWithPausedMusicStaysIdle() { expect(idle, .playback(.paused), .idle) }

    @Test func playerClosingEndsPeek() { expect(peek, .playback(.none), .idle, [.cancel(.pausedIdle)]) }

    @Test func playbackChangesDoNotCloseAnOpenPanel() {
        expect(expandedWithMusic, .playback(.none), .expanded, [.cancel(.pausedIdle)])
        expect(expandedFromIdle, .playback(.playing), .expanded, [.cancel(.pausedIdle)])
        expect(dropTarget, .playback(.playing), .dropTarget, [.cancel(.pausedIdle)])
    }

    @Test func pauseTimeoutWhileOpenClosesToIdleLater() {
        var m = expandedWithMusic
        _ = m.handle(.playback(.paused))
        expect(m, .timerFired(.pausedIdle), .expanded)
        _ = m.handle(.timerFired(.pausedIdle))
        _ = m.handle(.pointerExited)
        expect(m, .timerFired(.leave), .idle)
    }

    @Test func unhidingReturnsToTheRightState() {
        expect(hidden, .hide(false), .idle)
        var m = hidden
        _ = m.handle(.playback(.playing))
        #expect(m.state == .hidden)
        expect(m, .hide(false), .peek)
    }

    @Test func unhidingUnderThePointerRestartsHover() {
        var m = hidden
        _ = m.handle(.pointerEntered)
        expect(m, .hide(false), .idle, [.start(.hover)])
        expect(hidden, .timerFired(.hover), .hidden)
    }

    @Test func unhidingWhenVisibleDoesNothing() { expect(expandedWithMusic, .hide(false), .expanded) }

    @Test func aGlanceKeepsTheWingsWithoutMusic() {
        var machine = NotchStateMachine()
        #expect(machine.handle(.glance(true)) == [] && machine.state == .peek && !machine.showsMusic)
        _ = machine.handle(.playback(.playing))
        _ = machine.handle(.playback(.none))
        #expect(machine.state == .peek)
        _ = machine.handle(.glance(false))
        #expect(machine.state == .idle)
    }

    @Test func aQuestionKeepsThePanelOpen() {
        var machine = NotchStateMachine()
        #expect(machine.handle(.attention(true)) == [.cancel(.hover), .cancel(.leave)] && machine.state == .expanded)
        // Looking at it and going away again does not close it.
        _ = machine.handle(.pointerEntered)
        #expect(machine.handle(.pointerExited) == [])
        #expect(machine.handle(.timerFired(.leave)) == [] && machine.state == .expanded)
        #expect(machine.handle(.attention(false)) == [.start(.leave)])
        _ = machine.handle(.timerFired(.leave))
        #expect(machine.state == .idle)
    }

    @Test func anAnswerLetsItClose() {
        var machine = NotchStateMachine()
        _ = machine.handle(.attention(true))
        #expect(machine.handle(.attention(false)) == [.start(.leave)])
        _ = machine.handle(.attention(true))
        _ = machine.handle(.pointerEntered)
        #expect(machine.handle(.attention(false)) == [] && machine.state == .expanded)
        _ = machine.handle(.attention(true))
        _ = machine.handle(.dismissed)
        #expect(machine.state == .idle)
    }

    @Test func aHiddenNotchStaysHidden() {
        var machine = NotchStateMachine()
        _ = machine.handle(.hide(true))
        #expect(machine.handle(.attention(true)) == [] && machine.state == .hidden)
    }

    @Test func aNoticeShowsAndGoesWithoutOpeningThePanel() {
        var machine = NotchStateMachine()
        _ = machine.handle(.playback(.playing))
        #expect(machine.handle(.notice(true)) == [.cancel(.hover)] && machine.state == .notice)
        #expect(machine.handle(.pointerEntered) == [])
        _ = machine.handle(.timerFired(.hover))
        #expect(machine.state == .notice)
        _ = machine.handle(.pointerExited)
        #expect(machine.handle(.notice(false)) == [] && machine.state == .peek)
    }

    @Test func aNoticeWaitsBehindAnOpenPanel() {
        var machine = NotchStateMachine()
        _ = machine.handle(.attention(true))
        #expect(machine.handle(.notice(true)) == [] && machine.state == .expanded)
        _ = machine.handle(.attention(false))
        _ = machine.handle(.timerFired(.leave))
        #expect(machine.state == .notice)
        // A question is more important.
        _ = machine.handle(.attention(true))
        #expect(machine.state == .expanded)
    }
}
