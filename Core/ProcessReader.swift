import Darwin
import Foundation

/// Every process, each time compared with the last reading.
actor ProcessReader {
    private var last: (sample: ProcessSample, rows: [ProcessRow], time: ContinuousClock.Instant)?
    private var users: [UInt32: String] = [:]
    private static let secondsPerTick: Double = {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    func read() async -> Reading<[ProcessRow]> {
        let pids = AppOwner.allPids(), now = ContinuousClock.now
        guard !pids.isEmpty else {
            last = nil
            return .unavailable("macOS did not list the processes")
        }
        let hidden: [AdminTask.Figures] = await Admin.ask(.figures) ?? []
        let admin = Dictionary(hidden.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        // After listing, so `ps` is never in its own list.
        let others = !admin.isEmpty ? [:] : AppTrafficReader.run(["/bin/ps", "-axo", "pid=,rss=,time="], timeout: 2).value.map(Self.parse) ?? [:]
        let sample = ProcessSample(entries: pids.compactMap { entry($0, others, admin[$0]) })
        let rows = ProcessSample.rows(from: last?.sample, shown: last?.rows ?? [], to: sample, seconds: last.map { (now - $0.time) / .seconds(1) } ?? 0)
        last = (sample, rows, now)
        return .value(rows)
    }

    private func entry(_ pid: Int32, _ others: [Int32: ProcessSample.Counters], _ admin: AdminTask.Figures?) -> ProcessSample.Entry? {
        guard let info = Self.info(pid) else { return nil }
        let path = AppOwner.path(pid) ?? ""
        let name = path.split(separator: "/").last.map(String.init) ?? withUnsafeBytes(of: info.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var entry = ProcessSample.Entry(pid: pid, parent: Int32(truncatingIfNeeded: info.pbsi_ppid), responsible: pid, uid: info.pbsi_uid, user: user(info.pbsi_uid),
                                        path: path, name: name, isPaused: info.pbsi_status == UInt32(SSTOP), counters: admin?.counters ?? others[pid], adminStart: admin?.started)
        if entry.parent <= 1 { entry.responsible = AppOwner.responsible(pid) }
        if let (started, counters) = Self.counters(pid) { (entry.started, entry.counters) = (started, counters) }
        return entry
    }

    /// Nil if macOS hides them.
    static func counters(_ pid: Int32) -> (started: UInt64, counters: ProcessSample.Counters)? {
        guard let usage = usage(pid) else { return nil }
        var task = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { return nil }
        return (usage.ri_proc_start_abstime, .init(cpuSeconds: Double(usage.ri_user_time + usage.ri_system_time) * secondsPerTick, memory: usage.ri_phys_footprint,
                               detail: .init(joules: Double(usage.ri_energy_nj) / 1e9, read: usage.ri_diskio_bytesread, written: usage.ri_diskio_byteswritten,
                                             threads: Int(task.pti_threadnum))))
    }

    private func user(_ uid: UInt32) -> String {
        if let name = users[uid] { return name }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? String(uid)
        users[uid] = name
        return name
    }

    /// Also answers for other users' processes.
    static func info(_ pid: Int32) -> proc_bsdshortinfo? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func usage(_ pid: Int32) -> rusage_info_v6? {
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return result == 0 ? usage : nil
    }

    /// Lines such as "  607 310272 14:25.67": number, memory in KB, processor time.
    static func parse(_ output: String) -> [Int32: ProcessSample.Counters] {
        var result: [Int32: ProcessSample.Counters] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 3, let pid = Int32(fields[0]), let memory = UInt64(fields[1]) else { continue }
            // `ps` writes the decimal sign of the user's region.
            let parts = fields[2].replacing(",", with: ".").split(separator: ":").map { Double($0) }
            guard !parts.contains(nil) else { continue }
            result[pid] = .init(cpuSeconds: parts.reduce(0) { $0 * 60 + ($1 ?? 0) }, memory: memory * 1024)
        }
        return result
    }
}
