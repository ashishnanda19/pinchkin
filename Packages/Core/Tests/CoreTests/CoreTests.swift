import Foundation
import Testing
@testable import Core

private func snapshot(playing: Bool = true, elapsed: TimeInterval = 10, rate: Double = 1, duration: TimeInterval? = 100) -> PlaybackSnapshot {
    PlaybackSnapshot(
        track: Track(title: "T", artist: nil, album: nil, duration: duration, sourceBundleID: "b"),
        isPlaying: playing, elapsed: elapsed, measuredAt: Date(timeIntervalSince1970: 1000), rate: rate, artwork: nil)
}

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1000 + seconds) }

@Suite struct PositionTests {
    @Test func advancesWhilePlaying() { #expect(snapshot().position(at: at(5)) == 15) }
    @Test func respectsRate() { #expect(snapshot(rate: 2).position(at: at(5)) == 20) }
    @Test func staysPutWhilePaused() { #expect(snapshot(playing: false).position(at: at(5)) == 10) }
    @Test func clampsToDuration() { #expect(snapshot().position(at: at(500)) == 100) }
    @Test func clampsToZeroWhenTheClockIsBehind() { #expect(snapshot().position(at: at(-50)) == 0) }
    @Test func liveStreamHasNoUpperBound() { #expect(snapshot(duration: nil).position(at: at(500)) == 510) }
    @Test func emptySnapshotIsAtZero() { #expect(PlaybackSnapshot.empty.position(at: .now) == 0) }
}

@Suite struct TrackTests {
    private func track(_ title: String, _ artist: String?, duration: TimeInterval? = nil) -> Track {
        Track(title: title, artist: artist, album: nil, duration: duration, sourceBundleID: "b")
    }
    @Test func idIgnoresDuration() { #expect(track("a", "b", duration: 1).id == track("a", "b", duration: 2).id) }
    @Test func idKeepsPartsApart() { #expect(track("ab", "c").id != track("a", "bc").id) }
}

@MainActor
@Suite final class SettingsTests {
    private nonisolated let suite = "CoreTests-\(UUID().uuidString)"
    private func defaults() -> UserDefaults { UserDefaults(suiteName: suite)! }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    @Test func startsWithDefaults() {
        let s = AppSettings(defaults: defaults())
        #expect(s.pillMode == .mainScreen)
        #expect(s.hoverDelay == 0.15)
        #expect(!s.bendingGlass && !s.hidesInFullScreen && s.stageDisplays == .main && s.stageChosenDisplays.isEmpty)
        #expect(s.stageMode == .off && s.lyricsOffset == 0 && s.shelfExpiry == .day)
    }

    @Test func survivesRestart() {
        let d = defaults()
        let s = AppSettings(defaults: d)
        s.pillMode = .allScreens
        s.hoverDelay = 0.4
        s.bendingGlass = true
        s.hidesInFullScreen = true
        for change in [StageChange.displays(.chosen), .display("A", isOn: true), .display("B", isOn: true), .display("A", isOn: false)] { s.apply(change) }
        s.stageMode = .off
        s.lyricsOffset = -0.75
        s.shelfExpiry = .never
        let restarted = AppSettings(defaults: d)
        #expect(restarted.pillMode == .allScreens)
        #expect(restarted.hoverDelay == 0.4)
        #expect(restarted.bendingGlass)
        #expect(restarted.hidesInFullScreen && restarted.stageDisplays == .chosen && restarted.stageChosenDisplays == ["B"])
        #expect(restarted.stageMode == .off && restarted.lyricsOffset == -0.75 && restarted.shelfExpiry == .never)
    }

    @Test func noLyricsAndNoStageBeforeTheWelcome() {
        let d = defaults(), s = AppSettings(defaults: d)
        #expect(!s.welcomeDone && !s.wantsLyrics && s.stageMode == .off)
        s.stageMode = .always
        #expect(!s.wantsLyrics)
        s.finishWelcome()
        #expect(s.wantsLyrics && s.stageMode == .always)
        s.apply(.lyrics(false))
        #expect(!s.wantsLyrics)
        #expect(AppSettings(defaults: d).welcomeDone)
    }

    @Test func theWelcomeTurnsTheStageOnUnlessTheUserChose() {
        let fresh = AppSettings(defaults: defaults())
        fresh.finishWelcome()
        #expect(fresh.stageMode == .whilePlaying && fresh.wantsLyrics)
        #expect(AppSettings(defaults: defaults()).stageMode == .whilePlaying)
        fresh.stageMode = .off
        fresh.finishWelcome()
        #expect(fresh.stageMode == .off && !fresh.wantsLyrics)
    }

    @Test func theWelcomeKeepsAStageThatWasSwitchedOff() {
        let s = AppSettings(defaults: defaults())
        s.stageMode = .off
        s.finishWelcome()
        #expect(s.stageMode == .off)
    }

    @Test func rejectsBadStoredValues() {
        let d = defaults()
        d.set("nonsense", forKey: "notch.pillMode")
        d.set(99.0, forKey: "notch.hoverDelay")
        let s = AppSettings(defaults: d)
        #expect(s.pillMode == .mainScreen)
        #expect(s.hoverDelay == 1)
    }
}

@MainActor
@Test func dispatcherForwardsActions() {
    var received: [AppAction] = []
    let dispatcher = ActionDispatcher { received.append($0) }
    dispatcher.send(.playback(.next))
    dispatcher.send(.seek(to: 12))
    #expect(received == [.playback(.next), .seek(to: 12)])
}

@Suite struct StageModeTests {
    @Test(arguments: StageMode.allCases, [true, false])
    func aPressAlwaysShowsOrHidesTheStage(mode: StageMode, isPlaying: Bool) {
        #expect(mode.toggled(isPlaying: isPlaying).isShown(isPlaying: isPlaying) != mode.isShown(isPlaying: isPlaying))
    }
}

@MainActor
@Suite struct StageSettingsTests {
    @Test func startAsDesignedAndSurviveARestart() throws {
        let name = "stage-settings-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = AppSettings(defaults: defaults)
        #expect(first.stageDisplays == .main && first.stageGlow == 1 && first.stageShowsPoster && first.stageShowsLyrics)
        #expect(!first.stageSavesEnergy && !first.stageHidesFromCapture && first.stageOnLockScreen && !first.stageKeepsDisplayOn)
        first.apply(.keepsDisplayOn(true))
        first.apply(.onLockScreen(false))
        for change in [StageChange.displays(.all), .glow(9), .poster(false), .lyrics(false), .savesEnergy(true), .hidesFromCapture(true)] { first.apply(change) }
        let second = AppSettings(defaults: defaults)
        #expect(second.stageDisplays == .all && second.stageGlow == AppSettings.stageGlowRange.upperBound && !second.stageShowsPoster && !second.stageShowsLyrics)
        // Only one of the two can be on the lock screen, and the choice is kept.
        #expect(first.lockLook == .nothing && first.playerStays && !first.playerFloats && !first.catchesAirDrop)
        first.lockLook = .player
        #expect(!first.stageOnLockScreen && AppSettings(defaults: defaults).lockLook == .player)
        first.lockLook = .stage
        #expect(first.stageOnLockScreen && !first.playerOnLockScreen)
        first.lockLook = .nothing
        #expect(second.stageSavesEnergy && second.stageHidesFromCapture && !second.stageOnLockScreen && second.stageKeepsDisplayOn)
    }
}
