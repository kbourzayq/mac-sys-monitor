@preconcurrency import Darwin
import Foundation
import IOKit

public protocol SystemReading: Sendable {
    func cpuTicks() throws(ReadError) -> [CoreTicks]
    func load() throws(ReadError) -> LoadAverage
    func memory() throws(ReadError) -> MemoryUsage
    func swapUsed() throws(ReadError) -> UInt64
    func pressure() throws(ReadError) -> MemoryPressure
    func thermal() throws(ReadError) -> ThermalState
    func uptime() throws(ReadError) -> Double
}

public struct SystemReader: SystemReading {
    // Each mach_host_self() call adds a port reference, so keep one.
    private static let host = mach_host_self()

    public init() {}

    public func cpuTicks() throws(ReadError) -> [CoreTicks] {
        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(Self.host, PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else {
            throw ReadError("macOS did not return CPU counters (error \(result))")
        }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        guard Int(infoCount) >= Int(coreCount) * states else { throw ReadError("macOS returned incomplete CPU counters") }
        return (0..<Int(coreCount)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * states + Int(state)]) }
            return CoreTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM),
                             idle: ticks(CPU_STATE_IDLE), nice: ticks(CPU_STATE_NICE))
        }
    }

    public func load() throws(ReadError) -> LoadAverage {
        var loads = [0.0, 0.0, 0.0]
        guard getloadavg(&loads, 3) == 3 else { throw ReadError("macOS did not return the load average") }
        return LoadAverage(one: loads[0], five: loads[1], fifteen: loads[2])
    }

    public func memory() throws(ReadError) -> MemoryUsage {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(Self.host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw ReadError("macOS did not return memory counters (error \(result))") }
        let pages = MemoryPages(internal: UInt64(stats.internal_page_count), purgeable: UInt64(stats.purgeable_count),
                                external: UInt64(stats.external_page_count), wired: UInt64(stats.wire_count),
                                compressed: UInt64(stats.compressor_page_count))
        guard let usage = Calculator.memory(pages: pages, pageSize: UInt64(getpagesize()),
                                            total: ProcessInfo.processInfo.physicalMemory) else {
            throw ReadError("macOS returned memory counters that don't add up")
        }
        return usage
    }

    public func swapUsed() throws(ReadError) -> UInt64 {
        try Self.sysctl("vm.swapusage", as: xsw_usage(), what: "swap use").xsu_used
    }

    public func pressure() throws(ReadError) -> MemoryPressure {
        let level = try Self.sysctl("kern.memorystatus_vm_pressure_level", as: Int32(0), what: "memory pressure")
        guard let pressure = MemoryPressure(rawValue: level) else {
            throw ReadError("macOS returned an unknown memory pressure level (\(level))")
        }
        return pressure
    }

    public func thermal() throws(ReadError) -> ThermalState {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: throw ReadError("macOS returned an unknown thermal state")
        }
    }

    public func uptime() throws(ReadError) -> Double {
        let boot = try Self.sysctl("kern.boottime", as: timeval(), what: "the start time")
        let uptime = Date().timeIntervalSince1970 - Double(boot.tv_sec)
        guard boot.tv_sec > 0, uptime >= 0 else { throw ReadError("macOS returned an impossible start time") }
        return uptime
    }

    static func sysctl<T: BitwiseCopyable>(_ name: String, as initial: T, what: String) throws(ReadError) -> T {
        var value = initial
        var size = MemoryLayout<T>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<T>.size else {
            throw ReadError("macOS did not return \(what)")
        }
        return value
    }
}

/// Facts that don't change while the app runs.
public struct Machine: Sendable {
    public let chip: Reading<String>
    public let coreGroups: [CoreGroup]
    public let hasBattery = BatteryReader.hasBattery
    /// The panel's pages that make sense on this Mac.
    public var pages: [PanelPage] { PanelPage.allCases.filter { $0 != .battery || hasBattery } }

    public init() {
        chip = Self.string("machdep.cpu.brand_string").map { .value($0) }
            ?? .unavailable("macOS did not return the chip name")
        // The M5 calls its "P" cores "Super", so take names from macOS.
        // shortcut: assumes two core levels, extend when a chip has a third type.
        let names = [
            "P": Self.string("hw.perflevel0.name") ?? "Performance",
            "E": Self.string("hw.perflevel1.name") ?? "Efficiency",
        ]
        coreGroups = Calculator.groups(coreCount: ProcessInfo.processInfo.processorCount,
                                       types: Self.coreTypes(), names: names)
    }

    private static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return text(bytes)
    }

    private static func text(_ bytes: some Sequence<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func coreTypes() -> [Int: String] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return [:] }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var types: [Int: String] = [:]
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func property(_ key: String) -> CFTypeRef? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
            }
            let rawID = property("logical-cpu-id")
            // The ID is a number on some Macs and little-endian bytes on others.
            let id = rawID as? Int ?? (rawID as? Data).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } }
            if let id, let type = property("cluster-type") as? Data { types[id] = text(type) }
        }
        return types
    }
}
