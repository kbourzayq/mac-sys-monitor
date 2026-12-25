import Observation

public struct HistoryPoint: Sendable, Equatable {
    public let time: ContinuousClock.Instant
    /// Nil when the reading failed: the graph shows a gap.
    public let cpu: Double?
    public let network: NetworkRate?
}

@MainActor @Observable
public final class Store {
    public private(set) var snapshot: SystemSnapshot?
    /// The last minute, oldest first.
    public private(set) var history: [HistoryPoint] = []
    public var alerts: [SystemAlert] { snapshot.map { SystemAlert.active(in: $0, history: history) } ?? [] }
    /// Nil while the Network page is closed or before its first reading.
    public private(set) var networkDetails: NetworkDetails?
    public private(set) var topApps: Reading<[AppTraffic]>?
    public private(set) var publicIP: Reading<String>?
    /// Called after every sample. The menu bar item is drawn by hand, so it can't observe the store.
    @ObservationIgnored public var onSample: ((SystemSnapshot) -> Void)?
    @ObservationIgnored private let sampler: Sampler
    @ObservationIgnored private let traffic = AppTrafficReader()
    @ObservationIgnored private let publicIPReader = PublicIPReader()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var pageTasks: [Task<Void, Never>] = []

    public nonisolated static let interval: Duration = .seconds(2)
    public nonisolated static let historyLength: Duration = .seconds(60)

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

    /// These readings cost more, and one asks a website, so they run only while the page shows them.
    public func openNetworkPage() {
        guard pageTasks.isEmpty else { return }
        // Separate tasks: a slow lookup or a stuck tool must not hold up the others.
        pageTasks = [
            repeating { store in
                let details = await store.sampler.networkDetails()
                if !Task.isCancelled { store.networkDetails = details }
            },
            repeating { store in
                let apps = await store.traffic.read()
                if !Task.isCancelled { store.topApps = apps }
            },
            repeating { store in
                guard let details = store.networkDetails else { return }
                let address: Reading<String> = switch details.interface {
                case .value: await store.publicIPReader.read(connection: details.connection)
                case .unavailable(let reason): .unavailable(reason)
                }
                if !Task.isCancelled { store.publicIP = address }
            },
        ]
    }

    public func closeNetworkPage() {
        pageTasks.forEach { $0.cancel() }
        pageTasks = []
        (networkDetails, topApps, publicIP) = (nil, nil, nil)
    }

    private func repeating(_ body: @escaping @MainActor (Store) async -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled, let self {
                await body(self)
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// The graph's lines: a failed reading or a long pause (such as sleep) starts a new one.
    public nonisolated static func segments(_ history: [HistoryPoint], _ value: (HistoryPoint) -> Double?) -> [[(time: ContinuousClock.Instant, value: Double)]] {
        var segments: [[(time: ContinuousClock.Instant, value: Double)]] = []
        var open = false
        for point in history {
            guard let value = value(point) else { open = false; continue }
            if open, let last = segments.last?.last, point.time - last.time <= interval * 2.5 {
                segments[segments.count - 1].append((point.time, value))
            } else {
                segments.append([(point.time, value)])
            }
            open = true
        }
        return segments
    }

    func record(_ snapshot: SystemSnapshot, at time: ContinuousClock.Instant) {
        self.snapshot = snapshot
        history.removeAll { $0.time < time - Self.historyLength }
        history.append(HistoryPoint(time: time, cpu: snapshot.cpu.value?.total, network: snapshot.network.value))
        onSample?(snapshot)
    }
}
