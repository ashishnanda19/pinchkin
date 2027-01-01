import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// The volume of the Mac, from 0 to 1.
public struct VolumeState: Equatable, Sendable {
    public var level: Double
    public var isMuted: Bool

    public init(level: Double, isMuted: Bool) { (self.level, self.isMuted) = (level, isMuted) }
}

public protocol VolumeSource: Sendable {
    /// The volume now and after every change, whoever makes it. nil while the output has no volume of its own, as many displays do.
    func states() -> AsyncStream<VolumeState?>
    func set(_ level: Double)
    func mute(_ isMuted: Bool)
}

/// The output chosen in macOS, through the public interface of Core Audio. It needs no permission. Everything happens on
/// one queue, because Bluetooth speakers take their time.
public final class MacVolume: VolumeSource, @unchecked Sendable {
    private let queue = DispatchQueue(label: "volume", qos: .userInitiated)
    // Only used on the queue.
    private var feed: AsyncStream<VolumeState?>.Continuation?
    private var device = AudioObjectID(kAudioObjectUnknown)
    /// For an output that cannot be muted: the level before.
    private var before: Double?
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.publish() }
    private lazy var moved: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.follow() }

    public init() {}

    public func states() -> AsyncStream<VolumeState?> {
        let (states, feed) = AsyncStream.makeStream(of: VolumeState?.self, bufferingPolicy: .bufferingNewest(1))
        queue.async { [self] in
            self.feed = feed
            var output = Self.output
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue, moved)
            follow()
        }
        feed.onTermination = { [weak self] _ in
            guard let self else { return }
            queue.async { self.leave() }
        }
        return states
    }

    public func set(_ level: Double) {
        queue.async { [self] in
            guard write(Self.volume, Float32(min(max(level, 0), 1))) else { return }
            before = nil
            // As the keys of the keyboard do it.
            if level > 0, read(Self.mute, UInt32(0)) == 1 { _ = write(Self.mute, UInt32(0)) }
        }
    }

    public func mute(_ isMuted: Bool) {
        queue.async { [self] in
            guard !write(Self.mute, UInt32(isMuted ? 1 : 0)) else { return }
            if isMuted {
                before = read(Self.volume, Float32(0)).map(Double.init)
                _ = write(Self.volume, Float32(0))
            } else if let before {
                _ = write(Self.volume, Float32(before))
                self.before = nil
            }
        }
    }

    // MARK: On the queue

    /// Another output was chosen.
    private func follow() {
        leaveDevice()
        device = Self.read(AudioObjectID(kAudioObjectSystemObject), Self.output, AudioObjectID(0)) ?? AudioObjectID(kAudioObjectUnknown)
        if device != kAudioObjectUnknown {
            for place in [Self.volume, Self.mute] {
                var place = place
                AudioObjectAddPropertyListenerBlock(device, &place, queue, changed)
            }
        }
        publish()
    }

    private func leaveDevice() {
        guard device != kAudioObjectUnknown else { return }
        for place in [Self.volume, Self.mute] {
            var place = place
            AudioObjectRemovePropertyListenerBlock(device, &place, queue, changed)
        }
        before = nil
    }

    private func leave() {
        leaveDevice()
        device = AudioObjectID(kAudioObjectUnknown)
        var output = Self.output
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue, moved)
        feed = nil
    }

    private func publish() {
        guard isSettable(Self.volume), let level = read(Self.volume, Float32(0)) else {
            feed?.yield(nil)
            return
        }
        feed?.yield(VolumeState(level: Double(level), isMuted: read(Self.mute, UInt32(0)) == 1))
    }

    // MARK: Core Audio

    private static let output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    /// All channels together, with their balance kept.
    private static let volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    private func isSettable(_ place: AudioObjectPropertyAddress) -> Bool {
        var place = place, answer = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &place) && AudioObjectIsPropertySettable(device, &place, &answer) == noErr && answer.boolValue
    }

    private func read<Value: BitwiseCopyable>(_ place: AudioObjectPropertyAddress, _ empty: Value) -> Value? { Self.read(device, place, empty) }

    private static func read<Value: BitwiseCopyable>(_ id: AudioObjectID, _ place: AudioObjectPropertyAddress, _ empty: Value) -> Value? {
        var place = place, value = empty, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(id, &place, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func write<Value: BitwiseCopyable>(_ place: AudioObjectPropertyAddress, _ value: Value) -> Bool {
        guard isSettable(place) else { return false }
        var place = place, value = value
        return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }
}

@MainActor
@Observable
public final class VolumeStore {
    /// nil while the output has no volume of its own.
    public private(set) var state: VolumeState?
    /// One press of a key, as on the keyboard.
    public static let step = 1.0 / 16

    @ObservationIgnored private let source: any VolumeSource
    @ObservationIgnored private var listening: Task<Void, Never>?

    public init(source: any VolumeSource) { self.source = source }

    public func start() {
        guard listening == nil else { return }
        listening = Task { [weak self, states = source.states()] in
            for await state in states where state != self?.state { self?.state = state }
        }
    }

    public func stop() {
        listening?.cancel()
        listening = nil
    }

    /// Shown at once, before the speaker has answered.
    public func set(_ level: Double) {
        guard state != nil else { return }
        let level = min(max(level, 0), 1)
        state = VolumeState(level: level, isMuted: level > 0 ? false : state?.isMuted ?? false)
        source.set(level)
    }

    public func mute(_ isMuted: Bool) {
        guard state != nil else { return }
        state?.isMuted = isMuted
        source.mute(isMuted)
    }
}

#if DEBUG
/// For probes and tests, which must not change how loud the Mac is.
public final class SampleVolume: VolumeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var state: VolumeState? = VolumeState(level: 0.5, isMuted: false)
    private var feed: AsyncStream<VolumeState?>.Continuation?

    public init() {}

    public func states() -> AsyncStream<VolumeState?> {
        let (states, feed) = AsyncStream.makeStream(of: VolumeState?.self)
        lock.withLock {
            self.feed = feed
            feed.yield(state)
        }
        return states
    }

    /// As if another app or the keyboard had done it.
    public func change(to new: VolumeState?) {
        lock.withLock {
            state = new
            feed?.yield(new)
        }
    }

    public func set(_ level: Double) { change(to: VolumeState(level: level, isMuted: false)) }
    public func mute(_ isMuted: Bool) { change(to: lock.withLock { state }.map { VolumeState(level: $0.level, isMuted: isMuted) }) }
}
#endif
