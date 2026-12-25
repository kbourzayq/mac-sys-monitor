public actor Sampler {
    private let reader: any SystemReading
    private var baseline: [CoreTicks]?

    public init(reader: any SystemReading = SystemReader()) {
        self.reader = reader
    }

    public func sample() -> SystemSnapshot {
        SystemSnapshot(
            cpu: cpu(),
            load: read(reader.load),
            memory: read(reader.memory),
            swapUsed: read(reader.swapUsed),
            pressure: read(reader.pressure),
            thermal: read(reader.thermal),
            uptime: read(reader.uptime)
        )
    }

    private func cpu() -> Reading<CPUUsage> {
        let ticks = read(reader.cpuTicks)
        let old = baseline
        // A failed read also drops the baseline, so the next reading starts fresh.
        baseline = ticks.value
        guard let new = ticks.value else { return .unavailable(ticks.reason ?? "") }
        guard let old else { return .unavailable("Measuring CPU use") }
        return Calculator.cpu(from: old, to: new).map { .value($0) }
            ?? .unavailable("macOS returned CPU counters that can't be compared")
    }

    private func read<T>(_ body: () throws(ReadError) -> T) -> Reading<T> {
        do throws(ReadError) { return .value(try body()) } catch { return .unavailable(error.reason) }
    }
}
