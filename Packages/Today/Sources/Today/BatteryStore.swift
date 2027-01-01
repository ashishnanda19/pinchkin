import Core
import Foundation
import IOKit.ps
import Observation

public struct BatteryState: Equatable, Sendable {
    /// 0 to 100.
    public var level: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    /// Until empty, or until full while charging. macOS needs a while to know.
    public var minutes: Int?

    public init(level: Int, isCharging: Bool, isPluggedIn: Bool, minutes: Int? = nil) {
        (self.level, self.isCharging, self.isPluggedIn, self.minutes) = (level, isCharging, isPluggedIn, minutes)
    }

    /// From one entry of macOS' list of power sources. nil for anything but a built-in battery.
    init?(description: [String: Any]) {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, description[kIOPSIsPresentKey] as? Bool != false,
              let current = description[kIOPSCurrentCapacityKey] as? Int, let most = description[kIOPSMaxCapacityKey] as? Int, most > 0 else { return nil }
        level = min(max(Int((Double(current) / Double(most) * 100).rounded()), 0), 100)
        isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
        isPluggedIn = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        // -1 stands for "still calculating".
        minutes = (description[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
    }

    var isLow: Bool { level <= 20 && !isPluggedIn }

    var summary: String {
        if isCharging { return minutes.map { "\(level)%, full in \(DayText.span(Double($0) * 60))" } ?? "\(level)%, charging" }
        if isPluggedIn { return "\(level)%, plugged in" }
        return minutes.map { "\(level)%, \(DayText.span(Double($0) * 60)) left" } ?? "\(level)%"
    }
}

/// The built-in battery, or nil on a Mac without one. macOS calls when something changes, so nothing is polled.
@MainActor
@Observable
public final class BatteryStore {
    public private(set) var state: BatteryState?
    @ObservationIgnored private var source: CFRunLoopSource?

    public init() {}

    public func start() {
        guard source == nil else { return }
        read()
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let store = Unmanaged<BatteryStore>.fromOpaque(context).takeUnretainedValue()
            // The source runs on the main run loop.
            MainActor.assumeIsolated { store.read() }
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    public func stop() {
        source.map(CFRunLoopSourceInvalidate)
        source = nil
    }

    private func read() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        let new = list.lazy.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }.compactMap(BatteryState.init(description:)).first
        if new != state { state = new }
    }

    #if DEBUG
    /// For the pictures of the probe only.
    public func pretend(_ state: BatteryState?) {
        stop()
        self.state = state
    }
    #endif
}
