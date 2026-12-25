import Observation

public struct CPUPoint: Sendable, Equatable {
    public let time: ContinuousClock.Instant
    /// Nil when the reading failed: the graph shows a gap.
    public let total: Double?
}

@MainActor @Observable
public final class Store {
    public private(set) var snapshot: SystemSnapshot?
    /// The last minute, oldest first.
    public private(set) var history: [CPUPoint] = []
    /// Called after every sample. The menu bar item is drawn by hand, so it can't observe the store.
    @ObservationIgnored public var onSample: ((SystemSnapshot) -> Void)?
    @ObservationIgnored private let sampler: Sampler
    @ObservationIgnored private var loop: Task<Void, Never>?

    public static let interval: Duration = .seconds(2)
    public static let historyLength: Duration = .seconds(60)

    public init(sampler: Sampler = Sampler()) {
        self.sampler = sampler
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self, sampler] in
            _ = await sampler.sample() // CPU use needs a starting point
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                let snapshot = await sampler.sample()
                guard let self else { return }
                self.record(snapshot, at: .now)
                try? await Task.sleep(for: Self.interval, tolerance: .milliseconds(200))
            }
        }
    }

    /// The graph's lines: a failed reading or a long pause (such as sleep) starts a new one.
    public static func segments(_ history: [CPUPoint]) -> [[(time: ContinuousClock.Instant, total: Double)]] {
        var segments: [[(time: ContinuousClock.Instant, total: Double)]] = []
        var open = false
        for point in history {
            guard let total = point.total else { open = false; continue }
            if open, let last = segments.last?.last, point.time - last.time <= interval * 2.5 {
                segments[segments.count - 1].append((point.time, total))
            } else {
                segments.append([(point.time, total)])
            }
            open = true
        }
        return segments
    }

    func record(_ snapshot: SystemSnapshot, at time: ContinuousClock.Instant) {
        self.snapshot = snapshot
        history.removeAll { $0.time < time - Self.historyLength }
        history.append(CPUPoint(time: time, total: snapshot.cpu.value?.total))
        onSample?(snapshot)
    }
}
