public enum Calculator {
    /// Nil when the samples can't be compared, or are too close together for a meaningful rate.
    public static func cpu(from old: [CoreTicks], to new: [CoreTicks]) -> CPUUsage? {
        guard old.count == new.count, !new.isEmpty else { return nil }
        let minimumTicks: UInt64 = 20 // 0.2 s at 100 ticks per second
        var allBusy: UInt64 = 0, allTicks: UInt64 = 0
        var cores: [Double] = []
        for (a, b) in zip(old, new) {
            // Counters are 32-bit and wrap, so subtract with wrapping.
            let deltas = [b.user &- a.user, b.system &- a.system, b.nice &- a.nice, b.idle &- a.idle]
            let ticks = deltas.reduce(0) { $0 + UInt64($1) }
            // A huge delta means a counter went backwards.
            // One bad core spoils the total, so the whole sample is dropped.
            guard deltas.allSatisfy({ $0 < UInt32.max / 2 }), ticks >= minimumTicks else { return nil }
            let busy = ticks - UInt64(deltas[3])
            cores.append(Double(busy) / Double(ticks))
            allBusy += busy
            allTicks += ticks
        }
        return CPUUsage(total: Double(allBusy) / Double(allTicks), cores: cores)
    }

    public static func memory(pages: MemoryPages, pageSize: UInt64, total: UInt64) -> MemoryUsage? {
        guard pages.internal >= pages.purgeable else { return nil }
        let usage = MemoryUsage(
            total: total,
            app: (pages.internal - pages.purgeable) * pageSize,
            wired: pages.wired * pageSize,
            compressed: pages.compressed * pageSize,
            cached: (pages.external + pages.purgeable) * pageSize
        )
        return total > 0 && usage.used <= total ? usage : nil
    }

    /// Groups cores by cluster type, in core order. `names` maps a type such as "E" to its display name.
    public static func groups(coreCount: Int, types: [Int: String], names: [String: String]) -> [CoreGroup] {
        var groups: [CoreGroup] = []
        for core in 0..<coreCount {
            let name = types[core].flatMap { names[$0] } ?? "Unknown type"
            if let last = groups.last, last.name == name {
                groups[groups.count - 1] = CoreGroup(name: name, cores: last.cores + [core])
            } else {
                groups.append(CoreGroup(name: name, cores: [core]))
            }
        }
        return groups
    }
}
