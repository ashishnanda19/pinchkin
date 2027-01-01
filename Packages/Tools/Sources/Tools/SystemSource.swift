import Darwin
import Foundation
import IOKit

/// What the Mac is doing at one moment. Rates are bytes per second.
public struct SystemReading: Equatable, Sendable {
    public enum Heat: Int, Sendable { case cool, warm, hot, critical }

    /// 0 to 1.
    public var cpu = 0.0
    /// nil if the graphics driver does not say.
    public var gpu: Double?
    public var memoryUsed: Int64 = 0, memoryTotal: Int64 = 1
    public var swapUsed: Int64 = 0
    public var diskFree: Int64 = 0, diskTotal: Int64 = 1
    public var down = 0.0, up = 0.0, read = 0.0, written = 0.0
    public var heat = Heat.cool

    public init() {}

    var memory: Double { Double(memoryUsed) / Double(max(memoryTotal, 1)) }
    var disk: Double { 1 - Double(diskFree) / Double(max(diskTotal, 1)) }
}

public protocol SystemSource: Sendable {
    func reading() async -> SystemReading
}

/// Counters that only ever grow. Two readings make a rate.
struct Counters: Equatable {
    var busy: UInt64 = 0, ticks: UInt64 = 0
    var down: UInt64 = 0, up: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0

    /// A counter that went back was reset, for example when a disk was removed. That says nothing about the rate.
    static func rate(_ old: UInt64, _ new: UInt64, _ seconds: Double) -> Double { new >= old && seconds > 0 ? Double(new - old) / seconds : 0 }

    func load(since old: Counters) -> Double {
        guard ticks > old.ticks, busy >= old.busy else { return 0 }
        return min(Double(busy - old.busy) / Double(ticks - old.ticks), 1)
    }
}

/// Reads the counters of macOS. Everything here is public and needs no permission, except that the names of the
/// graphics counters are not documented. Without them the GPU is left out.
public actor MacSystem: SystemSource {
    private let host = mach_host_self()
    private var last: (counters: Counters, time: ContinuousClock.Instant)?

    public init() {}

    public func reading() async -> SystemReading {
        // The first one needs something to compare with.
        if last == nil || last.map({ ContinuousClock.now - $0.time > .seconds(10) }) == true {
            last = (counters(), .now)
            try? await Task.sleep(for: .milliseconds(250))
            // macOS lets the counters of the processor rest for up to a second (measured). Without this the first reading could be 0%.
            for _ in 0..<9 where counters().ticks == last?.counters.ticks { try? await Task.sleep(for: .milliseconds(100)) }
        }
        var reading = SystemReading()
        let new = counters(), now = ContinuousClock.now
        if let (old, time) = last {
            let seconds = (now - time) / .seconds(1)
            reading.cpu = new.load(since: old)
            reading.down = Counters.rate(old.down, new.down, seconds)
            reading.up = Counters.rate(old.up, new.up, seconds)
            reading.read = Counters.rate(old.read, new.read, seconds)
            reading.written = Counters.rate(old.written, new.written, seconds)
        }
        last = (new, now)
        reading.gpu = Self.properties(of: "IOAccelerator").compactMap { ($0["PerformanceStatistics"] as? [String: Any])?["Device Utilization %"] as? Int }.max().map { min(Double($0) / 100, 1) }
        reading.memoryTotal = Int64(clamping: ProcessInfo.processInfo.physicalMemory)
        reading.memoryUsed = memoryUsed()
        reading.swapUsed = Self.swapUsed()
        if let values = try? URL(filePath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            reading.diskTotal = Int64(values.volumeTotalCapacity ?? 1)
            reading.diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
        }
        reading.heat = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .cool
        case .fair: .warm
        case .serious: .hot
        case .critical: .critical
        @unknown default: .cool
        }
        return reading
    }

    private func counters() -> Counters {
        var counters = Counters()
        var load = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let answer = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        if answer == KERN_SUCCESS {
            let (user, system, idle, nice) = load.cpu_ticks
            counters.busy = UInt64(user) + UInt64(system) + UInt64(nice)
            counters.ticks = counters.busy + UInt64(idle)
        }
        (counters.down, counters.up) = Self.network()
        for statistics in Self.properties(of: "IOBlockStorageDriver").compactMap({ $0["Statistics"] as? [String: Any] }) {
            counters.read += (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            counters.written += (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return counters
    }

    /// As in Activity Monitor: memory of apps, wired and compressed. Cached files do not count.
    private func memoryUsed() -> Int64 {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let answer = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        guard answer == KERN_SUCCESS else { return 0 }
        let pages = Int64(info.internal_page_count) - Int64(info.purgeable_count) + Int64(info.wire_count) + Int64(info.compressor_page_count)
        return max(pages, 0) * Int64(sysconf(_SC_PAGESIZE))
    }

    private static func swapUsed() -> Int64 {
        var usage = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Int64(clamping: usage.xsu_used) : 0
    }

    /// Wi-Fi and cable. A VPN runs through these too and would count twice.
    private static func network() -> (down: UInt64, up: UInt64) {
        var request = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&request, UInt32(request.count), nil, &size, nil, 0) == 0, size > 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, UInt32(request.count), &buffer, &size, nil, 0) == 0 else { return (0, 0) }
        var down: UInt64 = 0, up: UInt64 = 0
        buffer.withUnsafeBytes { bytes in
            var place = 0
            while place + MemoryLayout<if_msghdr>.size <= size {
                let header = bytes.loadUnaligned(fromByteOffset: place, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, place + MemoryLayout<if_msghdr2>.size <= size {
                    let message = bytes.loadUnaligned(fromByteOffset: place, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil, name[0] == 101, name[1] == 110 { // "en"
                        down += message.ifm_data.ifi_ibytes
                        up += message.ifm_data.ifi_obytes
                    }
                }
                place += Int(header.ifm_msglen)
            }
        }
        return (down, up)
    }

    private static func properties(of name: String) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [[String: Any]] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS, let all = properties?.takeRetainedValue() as? [String: Any] { found.append(all) }
        }
        return found
    }
}

enum SystemText {
    static func percent(_ value: Double) -> String { "\(Int((min(max(value, 0), 1) * 100).rounded()))%" }

    /// Three digits at most, so the number keeps its width.
    static func bytes(_ count: Double) -> String {
        var value = max(count, 0) / 1000, unit = 0
        let units = ["KB", "MB", "GB", "TB"]
        while value >= 999.5, unit < units.count - 1 { (value, unit) = (value / 1000, unit + 1) }
        return (unit == 0 || value >= 99.95 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)) + " " + units[unit]
    }

    /// Memory is counted in steps of 1024, as macOS does.
    static func memory(_ count: Int64) -> String { String(format: "%.1f GB", Double(count) / 1_073_741_824) }

    static func heat(_ heat: SystemReading.Heat) -> String {
        switch heat {
        case .cool: "Cool"
        case .warm: "Warm"
        case .hot: "Hot"
        case .critical: "Too hot"
        }
    }
}
