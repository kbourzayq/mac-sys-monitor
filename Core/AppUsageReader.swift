import Darwin

/// CPU, memory and energy of every process macOS lets us see. It hides other users' processes, mostly its own.
public actor AppUsageReader {
    private var baseline: (processes: [ProcessCounters], time: ContinuousClock.Instant)?
    /// CPU times come in the processor's own clock ticks.
    private let secondsPerTick: Double
    /// Seconds. A longer pause starts fresh.
    private let longestWindow: Double

    public init(longestWindow: Double = 15) {
        self.longestWindow = longestWindow
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        secondsPerTick = Double(base.numer) / Double(base.denom) / 1e9
    }

    public func read() -> Reading<[AppUsage]> {
        let old = baseline
        let processes = processes()
        let now = ContinuousClock.now
        baseline = processes.isEmpty ? nil : (processes, now)
        guard !processes.isEmpty else { return .unavailable("macOS did not list the running apps") }
        guard let old, let apps = Calculator.appUsage(from: old.processes, to: processes, seconds: (now - old.time) / .seconds(1), longest: longestWindow,
                                                      owner: { AppOwner.find($0) }) else {
            return .unavailable("Measuring app use")
        }
        return .value(apps)
    }

    private func processes() -> [ProcessCounters] {
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(0, count))).compactMap { pid in
            var usage = rusage_info_v6()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard result == 0 else { return nil }
            return ProcessCounters(pid: pid, started: usage.ri_proc_start_abstime,
                                   cpuSeconds: Double(usage.ri_user_time + usage.ri_system_time) * secondsPerTick,
                                   joules: Double(usage.ri_energy_nj) / 1e9, memory: usage.ri_phys_footprint)
        }
    }
}

enum AppOwner {
    /// The app a helper works for, such as Safari for its networking process.
    static func find(_ helper: Int32, fallbackName: String? = nil) -> (pid: Int32, name: String) {
        let pid = responsible(helper)
        return (pid, path(pid)?.split(separator: "/").last.map(String.init) ?? fallbackName ?? "Process \(pid)")
    }

    /// Itself if macOS doesn't say.
    static func responsible(_ helper: Int32) -> Int32 {
        typealias Lookup = @convention(c) (Int32) -> Int32
        // Undocumented, so it may be missing: then each process stands alone.
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        let found = symbol.map { unsafeBitCast($0, to: Lookup.self)(helper) } ?? helper
        return found > 0 ? found : helper
    }

    static func allPids() -> [Int32] {
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(0, count))))
    }

    static func path(_ pid: Int32) -> String? {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        return length > 0 ? String(decoding: path.prefix(Int(length)), as: UTF8.self) : nil
    }
}
