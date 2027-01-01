import Core
import Foundation
import Testing
@testable import NotchKit

@MainActor
@Suite(.timeLimit(.minutes(1))) struct ControllerTests {
    private let controller = NotchController(
        hoverDelay: { .milliseconds(30) }, delays: .init(leave: .milliseconds(30), pausedIdle: .milliseconds(30)))

    private func snapshot(playing: Bool) -> PlaybackSnapshot {
        PlaybackSnapshot(track: Track(title: "T", artist: nil, album: nil, duration: 9, sourceBundleID: "b"),
                         isPlaying: playing, elapsed: 0, measuredAt: .now, rate: 1, artwork: nil)
    }

    private func reach(_ state: NotchState) async throws {
        while controller.state != state { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func hoverOpensAndLeavingCloses() async throws {
        controller.setPointerInside(true)
        #expect(controller.state == .idle)
        try await reach(.expanded)
        controller.setPointerInside(false)
        #expect(controller.state == .expanded)
        try await reach(.idle)
    }

    @Test func passingOverDoesNotOpen() async throws {
        controller.setPointerInside(true)
        controller.setPointerInside(false)
        try await Task.sleep(for: .milliseconds(120))
        #expect(controller.state == .idle)
    }

    @Test func pausedMusicGoesIdle() async throws {
        controller.update(with: snapshot(playing: true))
        #expect(controller.state == .peek)
        controller.update(with: snapshot(playing: false))
        #expect(controller.state == .peek)
        try await reach(.idle)
    }

    @Test func invalidatingStopsTimers() async throws {
        controller.setPointerInside(true)
        controller.invalidate()
        try await Task.sleep(for: .milliseconds(120))
        #expect(controller.state == .idle)
    }
}
