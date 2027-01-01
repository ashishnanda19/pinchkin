import AppKit
import CoreAudio
import CoreMediaIO
import Synchronization

/// What macOS says about the microphone and the cameras. Reading and switching needs no permission, and nothing is recorded.
public struct CallState: Equatable, Sendable {
    /// Name of the microphone in use, or nil without one.
    public var microphone: String?
    public var canMute = false
    public var isMuted = false
    /// The app that listens to the microphone now.
    public var app: CallApp?
    public var isCameraOn = false

    public init() {}
}

public struct CallApp: Equatable, Sendable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) { (self.bundleID, self.name) = (bundleID, name) }

    /// Browsers and others listen through a helper, whose bundle id begins with theirs. Safari and FaceTime use parts of macOS.
    static func owner(of bundle: String, among running: [CallApp]) -> CallApp? {
        let parts = ["com.apple.WebKit": "com.apple.Safari", "com.apple.avconferenced": "com.apple.FaceTime"]
        let bundle = parts.first { bundle.hasPrefix($0.key) }?.value ?? bundle
        return running.filter { bundle == $0.bundleID || bundle.hasPrefix($0.bundleID + ".") }.max { $0.bundleID.count < $1.bundleID.count }
    }
}

public protocol CallSource: Sendable {
    func state() async -> CallState
    /// For every app at once. False if the microphone has no switch.
    func mute(_ isMuted: Bool) async -> Bool
}

public actor MacCalls: CallSource {
    public init() {}

    public func state() -> CallState {
        var state = CallState()
        if let device = Self.microphone {
            state.microphone = (Self.read(device, kAudioObjectPropertyName, "" as CFString) as String?) ?? "Microphone"
        }
        let heard = Self.heard()
        state.canMute = !heard.isEmpty && heard.allSatisfy(Self.hasSwitch)
        state.isMuted = state.canMute && heard.allSatisfy(Self.isMuted)
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { CallApp(bundleID: $0, name: app.localizedName ?? $0) } }
        state.app = Self.listeners().lazy.compactMap { CallApp.owner(of: $0, among: running) }.first
        state.isCameraOn = Self.isCameraOn
        return state
    }

    public func mute(_ isMuted: Bool) -> Bool {
        let heard = Self.heard()
        guard !heard.isEmpty, heard.allSatisfy(Self.hasSwitch) else { return false }
        // The one that the next call would take goes along.
        let all = heard.union(Self.microphone.map { [$0] } ?? []).filter(Self.hasSwitch)
        if isMuted {
            let new = all.filter { !Self.isMuted($0) }
            Self.mutedByUs.withLock { $0.formUnion(new) }
            return all.map { Self.set($0, true) }.allSatisfy(\.self)
        }
        // Also one that was in use when we muted it, and is not any more.
        let ours = Self.mutedByUs.withLock { ours in
            defer { ours = [] }
            return ours
        }
        return all.union(ours).map { Self.set($0, false) || !all.contains($0) }.allSatisfy(\.self)
    }

    /// At once, for the moment the app quits. Only what this app has muted: otherwise no app could hear the user any more,
    /// and nothing would tell why.
    public static func unmuteNow() { mutedByUs.withLock { $0.forEach { _ = set($0, false) } } }

    private static let mutedByUs = Mutex<Set<AudioObjectID>>([])

    /// The microphones that apps listen to now. An app can use another one than the one chosen in System Settings.
    /// Without a listener it is that one.
    private static func heard() -> Set<AudioObjectID> {
        let used = processes().filter(isListening).flatMap { list($0, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput) }
            // Apps that remove echo listen to a device made of several.
            .flatMap { device in
                let parts = list(device, kAudioAggregateDevicePropertyActiveSubDeviceList)
                return parts.isEmpty ? [device] : parts.filter { !list($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty }
            }
        return used.isEmpty ? Set(microphone.map { [$0] } ?? []) : Set(used)
    }

    private static func hasSwitch(_ device: AudioObjectID) -> Bool {
        var place = muteSwitch, isSettable = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &place) && AudioObjectIsPropertySettable(device, &place, &isSettable) == noErr && isSettable.boolValue
    }

    private static func isMuted(_ device: AudioObjectID) -> Bool { read(device, kAudioDevicePropertyMute, UInt32(0), scope: kAudioObjectPropertyScopeInput) == 1 }

    private static func set(_ device: AudioObjectID, _ isMuted: Bool) -> Bool {
        var place = muteSwitch, value: UInt32 = isMuted ? 1 : 0
        return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    private static var muteSwitch: AudioObjectPropertyAddress { .init(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain) }

    private static var microphone: AudioObjectID? {
        let id = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)) ?? 0
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Bundle ids of the processes that take sound in.
    private static func listeners() -> [String] {
        processes().filter(isListening).compactMap { read($0, kAudioProcessPropertyBundleID, "" as CFString) as String? }
    }

    static func processes() -> [AudioObjectID] { list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) }
    private static func isListening(_ process: AudioObjectID) -> Bool { read(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1 }

    private static func list(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var place = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &place, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(id, &place, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }

    private static var isCameraOn: Bool {
        func place(_ selector: Int) -> CMIOObjectPropertyAddress {
            .init(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        }
        var list = place(kCMIOHardwarePropertyDevices), size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.stride)
        guard CMIOObjectGetPropertyData(system, &list, 0, nil, size, &used, &ids) == noErr else { return false }
        return ids.contains { id in
            var running = place(kCMIODevicePropertyDeviceIsRunningSomewhere), value: UInt32 = 0, got: UInt32 = 0
            return CMIOObjectGetPropertyData(id, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &value) == noErr && value != 0
        }
    }

    static func read<Value>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: Value, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Value? {
        var place = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), value = empty, size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &place, 0, nil, &size, $0) } == noErr ? value : nil
    }
}

/// Finds the tab with a call in a browser, by the browser's own scripting commands. macOS asks the user once for each browser.
enum CallTab {
    enum Act { case show, close }

    /// Chrome's commands. Brave and Edge are built on Chrome and have the same.
    private static let likeChrome: Set<String> = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac"]
    static func isBrowser(_ bundleID: String) -> Bool { bundleID == "com.apple.Safari" || likeChrome.contains(bundleID) }

    /// In AppleScript, about the address `a`. A room of Meet is called abc-defg-hij; its start page is no call.
    static let isCall = "((a starts with \"https://meet.google.com/\" and (count of a) > 35 and character 28 of a is \"-\")"
        + ["https://app.zoom.us/wc/", "https://teams.microsoft.com/", "https://teams.live.com/"].map { " or a starts with \"\($0)\"" }.joined() + ")"

    /// Only fixed texts go into the script, never anything from outside.
    static func script(_ act: Act, in bundleID: String) -> String? {
        guard isBrowser(bundleID) else { return nil }
        let show = bundleID == "com.apple.Safari" ? "set current tab of w to t" : "set active tab index of w to i"
        return """
        tell application id "\(bundleID)"
            set found to 0
            repeat with w in windows
                repeat with t in tabs of w
                    set a to URL of t
                    if a is not missing value and \(isCall) then set found to found + 1
                end repeat
            end repeat
            \(act == .close ? "if found > 1 then return \"many\"" : "")
            repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                    set i to i + 1
                    set a to URL of t
                    if a is not missing value and \(isCall) then
                        \(act == .show ? "\(show)\n                set index of w to 1\n                activate" : "close t")
                        return "done"
                    end if
                end repeat
            end repeat
        end tell
        return "none"
        """
    }

    enum Answer: Equatable { case done, none, many, refused }

    /// In a process of its own, because the browser and the question of macOS can take their time.
    @concurrent static func run(_ act: Act, in bundleID: String) async -> Answer {
        guard let script = script(act, in: bundleID) else { return .none }
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, errors)
        guard (try? process.run()) != nil else { return .none }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // -1743: the user does not let us control this app.
        if problem.contains("-1743") { return .refused }
        return text.hasPrefix("done") ? .done : text.hasPrefix("many") ? .many : .none
    }
}
