import Foundation

/// One line of the Processes window.
public struct ProcessRow: Sendable, Equatable, Identifiable {
    /// macOS reuses process numbers, so a number alone could mean another process a moment later.
    public struct ID: Hashable, Sendable {
        public let pid: Int32
        let started: UInt64
    }

    public enum Change: Sendable { case new, ended }

    public let id: ID
    public let name, path, user: String
    public let uid: UInt32
    /// What started it or, when that is launchd, the app it works for.
    let parent: Int32?
    /// What really started it.
    public let launcher: Int32
    public let isPaused: Bool
    /// When a hidden process started, in admin mode. Not in `id`, which must stay the same when that is switched on.
    let adminStart: UInt64?
    /// 1 is one full core.
    public let cpu: Reading<Double>
    public let memory: Reading<UInt64>
    /// From `ps`, which counts memory in another way than for the user's own processes.
    public let isMemoryApproximate: Bool
    /// Bytes per second.
    public let read, written: Reading<Double>
    public let watts: Reading<Double>
    public let threads: Reading<Int>
    /// Since the last reading.
    public internal(set) var change: Change?

    public var pid: Int32 { id.pid }

    /// The app its file is in. A helper inside an app gets that app, not itself.
    var appPath: String? { path.range(of: ".app/").map { String(path[..<$0.upperBound].dropLast()) } }
    /// The apps whose icon it can use, best first. macOS keeps some helpers apart from the app they work for.
    public func appPaths(in rows: [Int32: ProcessRow]) -> [String] {
        var paths = [appPath], seen: Set<Int32> = [pid], above = path.contains(".xpc/") ? parent : nil
        while let pid = above, seen.insert(pid).inserted, let row = rows[pid] {
            paths.append(row.appPath)
            above = row.parent
        }
        return paths.compactMap { $0 }
    }
}

/// What macOS says about every process at one moment.
struct ProcessSample: Sendable {
    struct Entry: Sendable {
        var pid: Int32
        /// 0 when macOS hides it.
        var started: UInt64 = 0
        var parent: Int32 = 1
        /// The app it works for: itself if it stands alone, or if macOS doesn't say.
        var responsible: Int32
        var uid: UInt32 = 501
        var user = "me"
        var path: String
        var name: String
        var isPaused = false
        var counters: Counters?
        /// Of a hidden process, in admin mode.
        var adminStart: UInt64?
    }

    struct Counters: Codable, Sendable, Equatable {
        var cpuSeconds: Double
        var memory: UInt64
        /// Nil for other users' processes.
        var detail: Detail?
    }

    struct Detail: Codable, Sendable, Equatable {
        var joules: Double
        var read, written: UInt64
        var threads: Int
    }

    var entries: [Entry]

    /// `seconds`: since `old`. The processes that ended since then stay in the list once.
    static func rows(from old: ProcessSample?, shown: [ProcessRow], to new: ProcessSample, seconds: Double) -> [ProcessRow] {
        let known = Dictionary((old?.entries ?? []).map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let pids = Set(new.entries.map(\.pid))
        let canCompare = old != nil && (0.4...15).contains(seconds)
        let rows = new.entries.map { entry in
            let before = known[entry.pid].flatMap { $0.started == entry.started && ($0.adminStart ?? entry.adminStart) == (entry.adminStart ?? $0.adminStart) ? $0 : nil }
            func reading<Value>(_ value: (Counters) -> Value?) -> Reading<Value> {
                guard let counters = entry.counters else { return .unavailable("macOS did not give this process's figures") }
                return value(counters).map { .value($0) } ?? .unavailable("macOS shows this to administrators only")
            }
            func rate(_ value: (Counters) -> Double?) -> Reading<Double> {
                let now = reading(value)
                guard let total = now.value else { return now }
                // One that just started counts in full. One whose last figures are missing can't be compared.
                guard canCompare, let then = before.map({ $0.counters.flatMap(value) }) ?? 0 else { return .unavailable("Measuring, ready at the next refresh") }
                return .value(max(0, total - then) / seconds)
            }
            let parent = entry.parent > 1 && pids.contains(entry.parent) ? entry.parent : entry.responsible
            return ProcessRow(id: .init(pid: entry.pid, started: entry.started), name: entry.name, path: entry.path, user: entry.user, uid: entry.uid,
                              parent: parent != entry.pid && parent > 1 && pids.contains(parent) ? parent : nil, launcher: entry.parent, isPaused: entry.isPaused, adminStart: entry.adminStart,
                              cpu: rate(\.cpuSeconds), memory: reading(\.memory), isMemoryApproximate: entry.counters.map { $0.detail == nil } ?? false,
                              read: rate { $0.detail.map { Double($0.read) } }, written: rate { $0.detail.map { Double($0.written) } },
                              watts: rate { $0.detail?.joules }, threads: reading { $0.detail?.threads },
                              change: old != nil && before == nil ? .new : nil)
        }
        return rows + shown.filter { $0.change != .ended && !pids.contains($0.pid) }.map {
            var row = $0
            row.change = .ended
            return row
        }
    }
}

public struct ProcessSort: Sendable, Equatable {
    public enum Column: String, CaseIterable, Sendable {
        case name = "Name", id = "ID", user = "User", cpu = "CPU", memory = "Memory", read = "Read", written = "Write", watts = "Energy", threads = "Threads"
        /// These start with A or 1, the others with the highest.
        public var startsAscending: Bool { [.name, .id, .user].contains(self) }
    }

    public var column: Column
    public var isAscending: Bool

    public init(_ column: Column = .cpu, isAscending: Bool = false) { (self.column, self.isAscending) = (column, isAscending) }

    func number(_ row: ProcessRow) -> Double? {
        switch column {
        case .name, .user: nil
        case .id: Double(row.pid)
        case .cpu: row.cpu.value
        case .memory: row.memory.value.map { Double($0) }
        case .read: row.read.value
        case .written: row.written.value
        case .watts: row.watts.value
        case .threads: row.threads.value.map(Double.init)
        }
    }
}

/// The rows to show, in order. As a list, everything is at the top.
public struct ProcessTree: Sendable {
    public private(set) var top: [Int32] = []
    public private(set) var children: [Int32: [Int32]] = [:]
    public let rows: [Int32: ProcessRow]
    /// Running processes that match the search.
    public let matches: Int

    public init(_ all: [ProcessRow], isTree: Bool, search: String = "", sort: ProcessSort = ProcessSort()) {
        rows = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let search = search.trimmingCharacters(in: .whitespaces)
        let found = rows.values.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || $0.user.localizedStandardContains(search) || String($0.pid).hasPrefix(search)
        }
        matches = found.count { $0.change != .ended }

        var parents: [Int32: Int32] = [:]
        if isTree {
            for row in rows.values.sorted(by: { $0.pid < $1.pid }) {
                guard let parent = row.parent, rows[parent] != nil else { continue }
                // Two can point at each other: one started the other, which is the app it works for.
                var above: Int32? = parent
                while let current = above, current != row.pid { above = parents[current] }
                if above == nil { parents[row.pid] = parent }
            }
        }
        // What matches, and what it is under.
        var shown = Set<Int32>()
        for row in found {
            var pid: Int32? = row.pid
            while let current = pid, shown.insert(current).inserted { pid = parents[current] }
        }
        for pid in shown {
            if let parent = parents[pid] { children[parent, default: []].append(pid) } else { top.append(pid) }
        }

        // A group goes by its total, so a busy helper isn't lost under an idle app.
        var totals: [Int32: Double] = [:]
        func total(_ pid: Int32) -> Double? {
            let below = (children[pid] ?? []).compactMap(total)
            let own = rows[pid].flatMap(sort.number)
            let result = sort.column == .id ? own : own == nil && below.isEmpty ? nil : below.reduce(own ?? 0, +)
            totals[pid] = result
            return result
        }
        top.forEach { _ = total($0) }
        func text(_ pid: Int32) -> String { (sort.column == .user ? rows[pid]?.user : rows[pid]?.name) ?? "" }
        func isBefore(_ a: Int32, _ b: Int32) -> Bool {
            if [.name, .user].contains(sort.column) {
                let order = text(a).localizedStandardCompare(text(b))
                return order == .orderedSame ? a < b : (order == .orderedAscending) == sort.isAscending
            }
            switch (totals[a], totals[b]) {
            case (let x?, let y?): return x == y ? a < b : (x < y) == sort.isAscending
            // Missing readings go last either way.
            case (nil, nil): return a < b
            case (let x, _): return x != nil
            }
        }
        top.sort(by: isBefore)
        children = children.mapValues { $0.sorted(by: isBefore) }
    }

    /// Everything under it, at any depth.
    public func countBelow(_ pid: Int32) -> Int { (children[pid] ?? []).reduce(0) { $0 + 1 + countBelow($1) } }
}
