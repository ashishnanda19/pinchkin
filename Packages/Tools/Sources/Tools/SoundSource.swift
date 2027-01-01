import AppKit
import CoreAudio
import Synchronization

/// An app that has used the loudspeakers since it was opened.
struct SoundingApp: Equatable, Sendable {
    let bundleID: String
    let name: String
    let isPlaying: Bool
}

enum SoundProblem: Equatable, Sendable {
    /// The app plays, but only silence arrives here. Then macOS does not let us hear it, or it really is silent.
    case silent
    /// Core Audio refused.
    case failed(Int32)
}

protocol SoundSource: Sendable {
    func apps() async -> [SoundingApp]
    /// 1 leaves the app alone.
    func set(_ volume: Double, for bundleID: String) async
    func problems() async -> [String: SoundProblem]
}

/// Changes the volume of single apps. macOS has no switch for that, but lets an app take the sound of another one over:
/// it is silenced, and comes out here, softer. Nothing is recorded and nothing is kept.
/// An app at 100% is not touched at all, and nothing runs while nobody plays.
actor MacSound: SoundSource {
    private var volumes: [String: Double] = [:]
    private var channels: [String: SoundChannel] = [:]
    private var troubles: [String: SoundProblem] = [:]
    /// Once sound has arrived here we know that macOS allows it. Until then no app is silenced: after a "no" it would stay silent.
    private var mayHear = false
    private var isListening = false
    private var findingOut: Task<Void, Never>?
    private let queue = DispatchQueue(label: "sound.changes")

    func apps() -> [SoundingApp] {
        let running = Self.running()
        var playing: [String: Bool] = [:]
        for process in MacCalls.processes() {
            guard let app = Self.owner(of: process, among: running) else { continue }
            playing[app.bundleID] = playing[app.bundleID] == true || Self.isPlaying(process)
        }
        return running.compactMap { app in playing[app.bundleID].map { SoundingApp(bundleID: app.bundleID, name: app.name, isPlaying: $0) } }
    }

    func problems() -> [String: SoundProblem] { troubles }

    func set(_ volume: Double, for bundleID: String) {
        volumes[bundleID] = volume < 0.995 ? max(volume, 0) : nil
        listen()
        if let channel = channels[bundleID], volumes[bundleID] != nil { channel.gain.set(Self.gain(volume)) } else { refresh() }
    }

    /// The ear hears loudness in steps of the same ratio, so half the way is a quarter of the amplitude.
    static func gain(_ volume: Double) -> Float { Float(volume * volume) }

    private static func running() -> [CallApp] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }
            .compactMap { app in app.bundleIdentifier.map { CallApp(bundleID: $0, name: app.localizedName ?? $0) } }
    }

    private static func owner(of process: AudioObjectID, among running: [CallApp]) -> CallApp? {
        (MacCalls.read(process, kAudioProcessPropertyBundleID, "" as CFString) as String?).flatMap { CallApp.owner(of: $0, among: running) }
    }

    private static func isPlaying(_ process: AudioObjectID) -> Bool { MacCalls.read(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 }

    private static var output: String? {
        guard let device = MacCalls.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), device != kAudioObjectUnknown else { return nil }
        return MacCalls.read(device, kAudioDevicePropertyDeviceUID, "" as CFString) as String?
    }

    /// Apps come and go, and headphones are plugged in.
    private func listen() {
        guard !isListening else { return }
        isListening = true
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice] { watch(AudioObjectID(kAudioObjectSystemObject), selector) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in Task { await self?.restart() } }
    }

    private func watch(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var place = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(object, &place, queue) { [weak self] _, _ in Task { await self?.refresh() } }
    }

    /// Processes that are already watched. Their objects, and the listeners with them, end with the process.
    private var watched: Set<AudioObjectID> = []

    private func refresh() {
        let all = MacCalls.processes(), running = Self.running(), output = Self.output
        watched.formIntersection(all)
        var parts: [String: [AudioObjectID]] = [:]
        if !volumes.isEmpty { for process in all { if let app = Self.owner(of: process, among: running), volumes[app.bundleID] != nil { parts[app.bundleID, default: []].append(process) } } }
        for (bundleID, channel) in channels where volumes[bundleID] == nil || channel.processes != parts[bundleID]?.sorted() || channel.output != output {
            channel.close()
            channels[bundleID] = nil
        }
        troubles = troubles.filter { volumes[$0.key] != nil }
        guard let output else { return }
        for (bundleID, volume) in volumes {
            guard let processes = parts[bundleID]?.sorted() else { continue }
            for process in processes where watched.insert(process).inserted { watch(process, kAudioProcessPropertyIsRunningOutput) }
            let isPlaying = processes.contains(where: Self.isPlaying)
            if channels[bundleID] == nil {
                // Nothing is asked of macOS before there is something to hear.
                guard mayHear || isPlaying else { continue }
                do {
                    channels[bundleID] = try SoundChannel(processes: processes, output: output, silences: mayHear, gain: Self.gain(volume))
                    if case .failed = troubles[bundleID] { troubles[bundleID] = nil }
                } catch {
                    troubles[bundleID] = .failed((error as? SoundChannel.Refused)?.status ?? -1)
                    continue
                }
            }
            guard let channel = channels[bundleID] else { continue }
            if isPlaying {
                if let status = channel.start() { troubles[bundleID] = .failed(status) }
                if !mayHear { findOut() }
            } else { rest(bundleID, channel) }
        }
    }

    /// Waits for the first sound that is not silence. Every five seconds it starts again, because macOS may still be waiting
    /// for the answer of the user, and a tap made before the "yes" might stay silent (ASSUMPTION).
    private func findOut() {
        guard findingOut == nil else { return }
        findingOut = Task {
            for _ in 0..<24 where !mayHear && !channels.isEmpty {
                for _ in 0..<60 where !mayHear {
                    try? await Task.sleep(for: .milliseconds(80))
                    mayHear = channels.values.contains { $0.gain.hasHeard }
                }
                if !mayHear { for id in channels.keys { troubles[id] = .silent } }
                restart()
            }
            findingOut = nil
            if mayHear { troubles = troubles.filter { $0.value != .silent } } else { closeAll() }
        }
    }

    private func closeAll() {
        channels.values.forEach { $0.close() }
        channels = [:]
    }

    /// With new channels. Also after the Mac has slept, because nobody would hear an app whose channel did not wake up.
    private func restart() {
        closeAll()
        refresh()
    }

    /// A short pause between two songs does not count.
    private func rest(_ bundleID: String, _ channel: SoundChannel) {
        guard channel.isRunning else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard channels[bundleID] === channel, !channel.processes.contains(where: Self.isPlaying) else { return }
            channel.stop()
        }
    }

    /// At once, for the moment the app quits, so that every app sounds as before.
    static func letGoNow() { SoundChannel.closeAll() }
}

/// What the thread of the loudspeaker needs: no locks, no memory.
final class SoundGain: Sendable {
    private let target: Atomic<UInt32>
    private let heard = Atomic<Bool>(false)
    /// Only the thread of the loudspeaker uses it.
    nonisolated(unsafe) private var now: Float
    /// False while the app is only listened to. Then nothing comes out here, because it is still heard itself.
    private let isLoud: Bool

    init(_ gain: Float, isLoud: Bool) {
        target = Atomic(gain.bitPattern)
        (now, self.isLoud) = (gain, isLoud)
    }

    var hasHeard: Bool { heard.load(ordering: .relaxed) }
    func set(_ gain: Float) { target.store(gain.bitPattern, ordering: .relaxed) }

    /// From the stereo sound of the app, which comes last, to the first two channels of the loudspeaker.
    func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let to = isLoud ? Float(bitPattern: target.load(ordering: .relaxed)) : 0, from = isLoud ? now : 0
        now = to
        let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), targets = UnsafeMutableAudioBufferListPointer(output)
        for buffer in targets { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard let source = sources.last, let samples = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0 else { return }
        let channels = Int(source.mNumberChannels), frames = Int(source.mDataByteSize) / MemoryLayout<Float>.size / channels
        guard frames > 0 else { return }
        if !hasHeard { for index in 0..<frames * channels where samples[index] != 0 {
            heard.store(true, ordering: .relaxed)
            break
        } }
        guard from > 0 || to > 0 else { return }
        let step = (to - from) / Float(frames)
        var first = 0
        for buffer in targets {
            let wide = Int(buffer.mNumberChannels)
            defer { first += wide }
            guard first < 2, wide > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let length = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / wide)
            let isMono = targets.count == 1 && wide == 1
            for channel in 0..<min(wide, 2 - first) {
                let side = min(first + channel, channels - 1)
                for frame in 0..<length {
                    let gain = from + step * Float(frame + 1)
                    data[frame * wide + channel] = gain * (isMono && channels > 1 ? (samples[frame * channels] + samples[frame * channels + 1]) / 2 : samples[frame * channels + side])
                }
            }
        }
    }
}

/// One app that is taken over: a tap on its processes, and a private device that plays it on the loudspeaker in use.
final class SoundChannel: Sendable {
    struct Refused: Error { let status: OSStatus }
    private struct Parts { var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown), player: AudioDeviceIOProcID?, isRunning = false }

    let processes: [AudioObjectID]
    let output: String
    let gain: SoundGain
    private let parts = Mutex(Parts())
    private static let open = Mutex<[ObjectIdentifier: SoundChannel]>([:])

    init(processes: [AudioObjectID], output: String, silences: Bool, gain: Float) throws {
        (self.processes, self.output, self.gain) = (processes, output, SoundGain(gain, isLoud: silences))
        let tapID = UUID()
        do {
            try parts.withLock { parts in
                let wish = CATapDescription(stereoMixdownOfProcesses: processes)
                (wish.uuid, wish.name, wish.isPrivate, wish.muteBehavior) = (tapID, "Pinchkin", true, silences ? .muted : .unmuted)
                try Self.check(AudioHardwareCreateProcessTap(wish, &parts.tap))
                let device: [String: Any] = [
                    kAudioAggregateDeviceNameKey: "Pinchkin", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
                    kAudioAggregateDeviceMainSubDeviceKey: output,
                    // Only its loudspeaker. With the microphone of a headset macOS would show that someone listens.
                    kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output, kAudioSubDeviceInputChannelsKey: 0] as [String: Any]],
                    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapID.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]],
                ]
                try Self.check(AudioHardwareCreateAggregateDevice(device as CFDictionary, &parts.device))
                let gain = self.gain
                try Self.check(AudioDeviceCreateIOProcIDWithBlock(&parts.player, parts.device, nil) { _, input, _, output, _ in gain.render(input, output) })
            }
        } catch {
            close()
            throw error
        }
        Self.open.withLock { $0[ObjectIdentifier(self)] = self }
    }

    private static func check(_ status: OSStatus) throws { if status != noErr { throw Refused(status: status) } }

    var isRunning: Bool { parts.withLock(\.isRunning) }

    /// Tells what went wrong, or nil.
    func start() -> OSStatus? {
        parts.withLock { parts in
            guard !parts.isRunning, let player = parts.player else { return nil }
            let status = AudioDeviceStart(parts.device, player)
            parts.isRunning = status == noErr
            return status == noErr ? nil : status
        }
    }

    func stop() {
        parts.withLock { parts in
            guard parts.isRunning, let player = parts.player else { return }
            AudioDeviceStop(parts.device, player)
            parts.isRunning = false
        }
    }

    func close() {
        stop()
        parts.withLock { parts in
            if let player = parts.player { AudioDeviceDestroyIOProcID(parts.device, player) }
            if parts.device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(parts.device) }
            if parts.tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(parts.tap) }
            parts = Parts()
        }
        _ = Self.open.withLock { $0.removeValue(forKey: ObjectIdentifier(self)) }
    }

    static func closeAll() { open.withLock { Array($0.values) }.forEach { $0.close() } }
}
