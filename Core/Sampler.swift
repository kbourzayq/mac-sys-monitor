public actor Sampler {
    private let reader: any SystemReading
    private let networkReader: any NetworkReading
    private var baseline: [CoreTicks]?
    private var networkBaseline: (counters: NetworkCounters, time: ContinuousClock.Instant)?

    public init(reader: any SystemReading = SystemReader(), networkReader: any NetworkReading = NetworkReader()) {
        self.reader = reader
        self.networkReader = networkReader
    }

    public func sample() -> SystemSnapshot {
        SystemSnapshot(
            cpu: cpu(),
            load: Reading(reader.load),
            memory: Reading(reader.memory),
            swapUsed: Reading(reader.swapUsed),
            pressure: Reading(reader.pressure),
            thermal: Reading(reader.thermal),
            uptime: Reading(reader.uptime),
            network: network()
        )
    }

    private func cpu() -> Reading<CPUUsage> {
        let ticks = Reading(reader.cpuTicks)
        let old = baseline
        // A failed read also drops the baseline, so the next reading starts fresh.
        baseline = ticks.value
        guard let new = ticks.value else { return .unavailable(ticks.reason ?? "") }
        guard let old else { return .unavailable("Measuring CPU use") }
        return Calculator.cpu(from: old, to: new).map { .value($0) }
            ?? .unavailable("macOS returned CPU counters that can't be compared")
    }

    private func network() -> Reading<NetworkRate> {
        let counters = Reading(networkReader.counters)
        let now = ContinuousClock.now
        let old = networkBaseline
        networkBaseline = counters.value.map { ($0, now) }
        guard let new = counters.value else { return .unavailable(counters.reason ?? "") }
        guard let old else { return .unavailable("Measuring network speed") }
        return Calculator.rate(from: old.counters, to: new, seconds: (now - old.time) / .seconds(1)).map { .value($0) }
            ?? .unavailable("Measuring network speed")
    }

    public func networkDetails() -> NetworkDetails { networkReader.details() }
}
