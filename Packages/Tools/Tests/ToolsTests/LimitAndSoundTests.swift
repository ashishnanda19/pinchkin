import Core
import CoreAudio
import Foundation
import Testing
@testable import Tools

@Suite struct LimitAnswerTests {
    @Test func claude() throws {
        let line = #"{"type":"assistant","usage_report":{"rate_limits":{"limits":[{"kind":"session","group":"session","percent":12,"resets_at":"2027-01-01T11:50:00+00:00","scope":null},{"kind":"weekly_opus","group":"weekly","percent":90,"resets_at":null},{"kind":"weekly_all","group":"weekly","percent":44,"resets_at":"2027-01-06T06:00:00+00:00"}]}}}"#
        let limits = try #require(LimitAnswer.claude(Data(line.utf8)))
        #expect(limits.map(\.name) == ["5 hours", "Week"])
        #expect(abs(limits[0].left - 0.88) < 0.0001 && abs(limits[1].left - 0.56) < 0.0001)
        #expect(limits[0].resets == Date(timeIntervalSince1970: 1_798_804_200))
        #expect(LimitAnswer.claude(Data(#"{"type":"system"}"#.utf8)) == nil)
        #expect(LimitAnswer.claude(Data(#"{"type":"assistant","usage_report":{"rate_limits":null}}"#.utf8)) == [])
    }

    @Test func codex() throws {
        let text = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":74,"windowDurationMins":10080,"resetsAt":1798804200},"secondary":{"usedPercent":20,"windowDurationMins":300,"resetsAt":null}}}}"#
        let limits = try JSONDecoder().decode(LimitAnswer.Codex.self, from: Data(text.utf8)).limits
        #expect(limits.map(\.name) == ["5 hours", "Week"] && abs(limits[0].left - 0.8) < 0.0001 && limits[1].resets != nil)
        #expect(LimitAnswer.name(minutes: 43200) == "30 days" && LimitAnswer.name(minutes: nil) == "Limit" && LimitAnswer.name(minutes: 60) == "1 hour" && LimitAnswer.name(minutes: 1440) == "1 day")
    }

    @Test func antigravityCountsTheLowestOfEachWindow() throws {
        let text = #"{"command":{"name":"usage","data":{"groups":[{"buckets":[{"window":"weekly","remaining_fraction":1,"reset_time":"2027-01-08T07:36:21Z"}]},{"buckets":[{"window":"weekly","remaining_fraction":0.3,"reset_time":"2027-01-08T07:36:21Z"},{"window":"daily","remaining_fraction":0.5}]}]}}}"#
        let limits = try #require(LimitAnswer.antigravity(Data(text.utf8)))
        #expect(limits.map(\.name) == ["Daily", "Week"] && limits[1].left == 0.3 && limits[1].resets != nil)
    }

    @Test func whenItStartsAnew() {
        let now = Date(timeIntervalSince1970: 1_798_800_000)
        #expect(LimitText.resets(now.addingTimeInterval(6540), now: now) == "Resets in 1 h 49 min")
        #expect(LimitText.resets(now.addingTimeInterval(7200), now: now) == "Resets in 2 h")
        #expect(LimitText.resets(now.addingTimeInterval(90), now: now) == "Resets in 2 min")
        #expect(LimitText.resets(now.addingTimeInterval(-5), now: now) == "Resets now" && LimitText.resets(nil, now: now) == "")
        #expect(Limit(name: "", left: -0.2, resets: nil).left == 0)
    }

    /// Asks the real programs. They answer without using anything up.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_LIMITS"] != nil), arguments: CodingAgent.allCases) func realPrograms(agent: CodingAgent) async throws {
        let source = ProgramLimits()
        guard source.isInstalled(agent) else { return }
        let begin = Date.now, limits = try await source.limits(of: agent)
        print("\(agent.rawValue): \(limits.map { "\($0.name) \(LimitText.left($0)), \(LimitText.resets($0.resets, now: .now))" }) in \(String(format: "%.1f", Date.now.timeIntervalSince(begin))) s")
        #expect(!limits.isEmpty)
    }
}

private actor Counter: LimitSource {
    nonisolated let installed: [CodingAgent]
    private(set) var asked = 0
    private var fails = false
    init(_ installed: [CodingAgent]) { self.installed = installed }
    nonisolated func isInstalled(_ agent: CodingAgent) -> Bool { installed.contains(agent) }
    func limits(of agent: CodingAgent) throws -> [Limit] {
        asked += 1
        if fails { throw LimitProblem.signedOut }
        return [Limit(name: "Week", left: 0.5, resets: nil)]
    }
    func fail() { fails = true }
}

@MainActor private final class Clock { var now = Date(timeIntervalSince1970: 1_798_800_000) }

@MainActor private func until(_ done: () async -> Bool) async {
    for _ in 0..<300 { if await done() { return }; try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Suite struct LimitStoreTests {
    @Test func asksRarelyAndKeepsTheLastAnswer() async {
        let source = Counter([.claude]), clock = Clock(), store = LimitStore(source: source, now: { clock.now })
        store.setInView(true)
        await until { store.entries[.claude]?.limits.count == 1 }
        #expect(store.agents == [.claude])
        store.setInView(false)
        store.setInView(true)
        store.refresh()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await source.asked == 1)
        clock.now += 20
        await source.fail()
        store.refresh()
        await until { store.entries[.claude]?.problem != nil }
        #expect(await source.asked == 2)
        #expect(store.entries[.claude]?.limits.count == 1 && store.entries[.claude]?.problem == .signedOut && !store.isAsking)
        store.setInView(false)
    }
}

private actor Desk: SoundSource {
    var playing: Set<String> = ["a", "b"], open: Set<String> = ["a", "b", "c"]
    private(set) var volumes: [String: Double] = [:]
    func apps() -> [SoundingApp] { open.sorted().map { SoundingApp(bundleID: $0, name: $0.uppercased(), isPlaying: playing.contains($0)) } }
    func set(_ volume: Double, for bundleID: String) { volumes[bundleID] = volume }
    func problems() -> [String: SoundProblem] { [:] }
    func change(playing: Set<String>, open: Set<String>) { (self.playing, self.open) = (playing, open) }
}

@MainActor @Suite struct SoundStoreTests {
    @Test func rowsStayInTheirPlaceAndKeepTheirVolume() async {
        let desk = Desk(), store = SoundStore(source: desk)
        await store.look()
        #expect(store.rows.map(\.name) == ["A", "B"] && !store.isChanged)
        let a = store.rows[0].id, b = store.rows[1].id
        store.perform(.set(b, 0.4))
        await desk.change(playing: ["a", "c"], open: ["a", "c"])
        await store.look()
        // B was closed. It is softer than usual, so its row waits for it.
        #expect(store.rows.map(\.name) == ["A", "B", "C"] && store.rows[1].volume == 0.4 && !store.rows[1].isPlaying)
        await desk.change(playing: ["c"], open: ["c"])
        await store.look()
        #expect(store.rows.map(\.name) == ["B", "C"])
        store.perform(.set(a, 0.1))
        store.perform(.reset)
        await store.settled()
        #expect(await desk.volumes["b"] == 1)
        #expect(!store.isChanged)
    }

    @Test func silenceAndBack() async {
        let desk = Desk(), store = SoundStore(source: desk)
        await store.look()
        let id = store.rows[0].id
        store.perform(.set(id, 0.3))
        store.perform(.mute(id))
        #expect(store.rows[0].volume == 0)
        store.perform(.mute(id))
        #expect(store.rows[0].volume == 0.3)
        store.perform(.set(id, 0.99))
        #expect(store.rows[0].volume == 1)
        await store.settled()
        #expect(await desk.volumes["a"] == 1)
    }
}

@Suite struct SoundGainTests {
    /// Runs one round of the loudspeaker. `outputs` are the channels of each of its buffers.
    private func play(_ gain: SoundGain, _ input: [Float], channels: Int = 2, outputs: [Int] = [2]) -> [[Float]] {
        let frames = input.count / channels
        // A microphone first, which must not be heard.
        func buffer(_ values: [Float], _ channels: Int) -> AudioBuffer {
            let data = UnsafeMutableBufferPointer<Float>.allocate(capacity: values.count)
            _ = data.initialize(from: values)
            return AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(values.count * MemoryLayout<Float>.size), mData: data.baseAddress)
        }
        let sources = AudioBufferList.allocate(maximumBuffers: 2), targets = AudioBufferList.allocate(maximumBuffers: outputs.count)
        (sources[0], sources[1]) = (buffer([Float](repeating: 9, count: frames), 1), buffer(input, channels))
        // Rubbish from the round before, which must not be heard either.
        for (index, wide) in outputs.enumerated() { targets[index] = buffer([Float](repeating: 7, count: wide * frames), wide) }
        gain.render(sources.unsafePointer, targets.unsafeMutablePointer)
        let results = targets.map { Array(UnsafeBufferPointer(start: $0.mData?.assumingMemoryBound(to: Float.self), count: Int($0.mDataByteSize) / MemoryLayout<Float>.size)) }
        for one in Array(sources) + Array(targets) { one.mData?.deallocate() }
        free(sources.unsafeMutablePointer)
        free(targets.unsafeMutablePointer)
        return results
    }

    @Test func softerWithoutAStep() {
        let gain = SoundGain(1, isLoud: true)
        #expect(play(gain, [1, 0.5, 1, 0.5]) == [[1, 0.5, 1, 0.5]] && gain.hasHeard)
        gain.set(0.5)
        // It goes down within one round, and then stays.
        #expect(play(gain, [1, 1, 1, 1]) == [[0.75, 0.75, 0.5, 0.5]])
        #expect(play(gain, [1, 1, 1, 1]) == [[0.5, 0.5, 0.5, 0.5]])
        gain.set(0)
        _ = play(gain, [1, 1])
        #expect(play(gain, [1, 1]) == [[0, 0]])
    }

    @Test func otherLoudspeakers() {
        #expect(play(SoundGain(1, isLoud: true), [1, 0.5, 1, 0.5], outputs: [1, 1]) == [[1, 1], [0.5, 0.5]])
        #expect(play(SoundGain(1, isLoud: true), [1, 0.5], outputs: [4]) == [[1, 0.5, 0, 0]])
        #expect(play(SoundGain(1, isLoud: true), [1, 0.5], outputs: [1]) == [[0.75]])
        #expect(play(SoundGain(1, isLoud: true), [0.3], channels: 1) == [[0.3, 0.3]])
    }

    @Test func onlyListensUntilItIsAllowed() {
        let gain = SoundGain(1, isLoud: false)
        #expect(play(gain, [0, 0]) == [[0, 0]] && !gain.hasHeard)
        #expect(play(gain, [0, 0.2]) == [[0, 0]] && gain.hasHeard)
    }

    @Test func loudnessForTheEar() { #expect(MacSound.gain(0.5) == 0.25 && MacSound.gain(1) == 1 && MacSound.gain(0) == 0) }
}
