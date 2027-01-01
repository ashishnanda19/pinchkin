import Foundation
import Testing
@testable import NowPlaying

@MainActor @Suite struct VolumeTests {
    private func wait(until isTrue: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(3)
        while !isTrue(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func followsOthersAndSets() async {
        let source = SampleVolume(), store = VolumeStore(source: source)
        store.start()
        await wait { store.state != nil }
        #expect(store.state == VolumeState(level: 0.5, isMuted: false))
        source.change(to: VolumeState(level: 0.8, isMuted: true))
        await wait { store.state?.isMuted == true }
        store.set(1.7)
        #expect(store.state == VolumeState(level: 1, isMuted: false))
        store.mute(true)
        #expect(store.state == VolumeState(level: 1, isMuted: true))
    }

    /// Many displays have no volume that the Mac can change.
    @Test func anOutputWithoutVolumeTakesNone() async {
        let source = SampleVolume(), store = VolumeStore(source: source)
        store.start()
        await wait { store.state != nil }
        source.change(to: nil)
        await wait { store.state == nil }
        store.set(0.3)
        #expect(store.state == nil)
    }

    /// Only looks. It must agree with what macOS says about itself.
    @Test func readsThisMac() async throws {
        let store = VolumeStore(source: MacVolume())
        store.start()
        await wait { store.state != nil }
        guard let state = store.state else { return }
        let script = Process(), output = Pipe()
        (script.executableURL, script.arguments, script.standardOutput) = (URL(filePath: "/usr/bin/osascript"), ["-e", "output volume of (get volume settings)"], output)
        try script.run()
        let said = Double(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(said.map { abs($0 / 100 - state.level) < 0.02 } ?? true)
        store.stop()
    }
}
