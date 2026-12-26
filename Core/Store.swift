import Foundation
import Observation

public struct HistoryPoint: Sendable, Equatable {
    public let time: ContinuousClock.Instant
    /// Nil when the reading failed: the graph shows a gap.
    public var cpu: Double?
    public var network: NetworkRate?
    public var temperatures: Temperatures?
    /// Of one process.
    public var memory: Double?

    /// Adds a reading of every process. One that is gone from the list is forgotten.
    static func add(_ rows: [ProcessRow], to old: [ProcessRow.ID: [HistoryPoint]], at time: ContinuousClock.Instant) -> [ProcessRow.ID: [HistoryPoint]] {
        Dictionary(rows.map { row in
            let kept = row.change == .new ? [] : (old[row.id] ?? []).filter { $0.time >= time - Store.historyLength }
            return (row.id, row.change == .ended ? kept : kept + [HistoryPoint(time: time, cpu: row.cpu.value, memory: row.memory.value.map { Double($0) })])
        }, uniquingKeysWith: { first, _ in first })
    }
}

public enum PanelPage: String, Codable, CaseIterable, Sendable {
    case system = "System", apps = "Apps", sensors = "Sensors", network = "Network", disk = "Disk", battery = "Battery", dev = "Dev"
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
    /// Every app. Nil while the Apps page is closed or before its first reading.
    public private(set) var apps: Reading<[AppUsage]>?
    /// Nil while the Apps page is closed or before its first reading.
    public private(set) var sleepBlockers: Reading<[SleepBlocker]>?
    /// Nil while the Sensors page is closed or before its first reading.
    public private(set) var sensors: SensorReadings?
    /// Only since the Sensors page was opened, up to a minute.
    public private(set) var sensorHistory: [HistoryPoint] = []
    /// Nil while the Disk page is closed or before its first reading.
    public private(set) var diskSpace: Reading<DiskSpace>?
    /// Nil while the Battery page is closed or before their first reading, like the next three.
    public private(set) var battery: Reading<Battery>?
    public private(set) var batteryHealth: Reading<BatteryHealth>?
    public private(set) var macPower: Reading<Double>?
    public private(set) var energyUse: EnergyUse?
    /// Nil while the Dev page is closed or before its first reading.
    public private(set) var portPrograms: Reading<[PortProgram]>?
    /// Being asked to stop now.
    public private(set) var stopping: Set<Int32> = []
    /// Still there after being asked. Until the page closes.
    public private(set) var notStopped: Set<Int32> = []
    /// Kept in memory until the app quits. Nil before the first analysis.
    public private(set) var diskAnalysis: Reading<DiskAnalysis>?
    /// What is left of the analysis' suggestions.
    public private(set) var cleanup: [CleanupItem] = []
    /// The last cleanup, until it is undone.
    public private(set) var trashed: [TrashedItem] = []
    /// What the last cleanup, or its undo, left where it was.
    public private(set) var cleanupProblems: [CleanupProblem] = []
    public private(set) var isCleaning = false
    /// Nil when no analysis is running.
    public private(set) var diskProgress: DiskScan.Progress?
    public private(set) var charts = ChartHistory()
    @ObservationIgnored public private(set) var appHistory = AppHistory()
    @ObservationIgnored private let noteReader = AppUsageReader(longestWindow: 60)
    @ObservationIgnored private var lastNote: ContinuousClock.Instant?
    /// Since the last note.
    @ObservationIgnored private var cpuSinceNote: [Double] = []
    public private(set) var isFindingSlowness = false
    /// Until the panel closes or shows another page.
    public private(set) var slowAnswer: SlowAnswer?
    /// Rpm, for the top of the fan's chart.
    public private(set) var fanMaximum: Double?
    /// While true, the charts get sensor readings on every refresh instead of once a minute.
    @ObservationIgnored public var isDashboardOpen = false
    /// While true, `glanceChip` is kept up to date.
    @ObservationIgnored public var isGlancing = false {
        didSet {
            guard isGlancing != oldValue else { return }
            glanceTask?.cancel()
            glanceChip = nil
            glanceTask = !isGlancing ? nil : repeating { store in
                let chip = await store.sensorReader.read(temperatures: .chip, fans: false, power: false).chip
                if !Task.isCancelled { store.glanceChip = chip }
            }
        }
    }
    public private(set) var glanceChip: Reading<Double>?
    /// Nil while the Processes window is closed or before its first reading.
    public private(set) var processes: Reading<[ProcessRow]>?
    /// What started and ended since the Processes window opened, newest first.
    public private(set) var timeline: [ProcessEvent] = []
    @ObservationIgnored private var watcher: ProcessWatcher?
    public func clearTimeline() { watcher?.clear() }
    @ObservationIgnored private var processTask: Task<Void, Never>?
    /// The last minute of each process, since the window opened.
    @ObservationIgnored private var processHistory: [ProcessRow.ID: [HistoryPoint]] = [:]
    public func history(of id: ProcessRow.ID) -> [HistoryPoint] { processHistory[id] ?? [] }
    @ObservationIgnored private var openings = 0
    /// While true, `processes` and `timeline` are kept up to date.
    @ObservationIgnored public var isProcessesOpen = false {
        didSet {
            guard isProcessesOpen != oldValue else { return }
            processTask?.cancel()
            processes = nil
            processHistory = [:]
            (watcher, timeline) = (nil, [])
            guard isProcessesOpen else { return }
            openings += 1
            let opening = openings
            watcher = ProcessWatcher { [weak self] events in
                Task { @MainActor in
                    // One from an earlier opening can still arrive.
                    if let self, self.isProcessesOpen, opening == self.openings { self.timeline = events }
                }
            }
            // A new one each time, so nothing is compared with an earlier opening.
            let reader = ProcessReader()
            processTask = repeating { store in
                let processes = await reader.read()
                guard !Task.isCancelled else { return }
                store.processHistory = HistoryPoint.add(processes.value ?? [], to: store.processHistory, at: .now)
                store.processes = processes
                store.watcher?.refresh()
            }
        }
    }
    @ObservationIgnored private var glanceTask: Task<Void, Never>?
    /// Only what the menu bar shows. Nil while it shows no sensor.
    public private(set) var menuBarSensors: SensorReadings?
    public var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            preferences.save(to: defaults)
            if let snapshot { onSample?(snapshot) }
        }
    }
    /// Called after every sample or changed setting. The menu bar item is drawn by hand, so it can't observe the store.
    @ObservationIgnored public var onSample: ((SystemSnapshot) -> Void)?
    /// Called when an alert that is turned on should be sent.
    @ObservationIgnored public var onNotice: ((DueNotice) -> Void)?
    /// Called when an analysis ends by itself.
    @ObservationIgnored public var onAnalysis: (() -> Void)?
    @ObservationIgnored private var noticeTimers: [Notice: NoticeTimer] = [:]
    @ObservationIgnored private var lastChipCheck: ContinuousClock.Instant?
    @ObservationIgnored private let sampler: Sampler
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let traffic = AppTrafficReader()
    @ObservationIgnored private let publicIPReader = PublicIPReader()
    @ObservationIgnored private let usage = AppUsageReader()
    @ObservationIgnored private let sensorReader = SensorReader()
    @ObservationIgnored private let batteryReader = BatteryReader()
    @ObservationIgnored private var diskScan: DiskScan?
    @ObservationIgnored private var lastClocks: (awake: SuspendingClock.Instant, all: ContinuousClock.Instant)?
    @ObservationIgnored private var lastMinute: ContinuousClock.Instant?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var slowTask: Task<Void, Never>?
    @ObservationIgnored private var pageTasks: [Task<Void, Never>] = []

    private var interval: Duration { .seconds(preferences.refresh) }
    public nonisolated static let historyLength: Duration = .seconds(60)

    public init(sampler: Sampler = Sampler(), defaults: UserDefaults = .standard) {
        self.sampler = sampler
        self.defaults = defaults
        preferences = .load(from: defaults)
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self, sampler] in
            _ = await sampler.sample() // CPU use needs a starting point
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                let snapshot = await sampler.sample()
                guard let self else { return }
                self.menuBarSensors = await self.readMenuBarSensors()
                await self.recordCharts(snapshot)
                await self.noteApps(snapshot)
                self.record(snapshot, at: .now)
                await self.checkNotices(snapshot)
                try? await Task.sleep(for: self.interval, tolerance: .milliseconds(200))
            }
        }
    }

    private func recordCharts(_ snapshot: SystemSnapshot) async {
        var readings: [Metric: Reading<Double>] = [
            .cpu: snapshot.cpu.map(\.total), .memory: snapshot.memory.map { Double($0.used) },
            .download: snapshot.network.map(\.down), .upload: snapshot.network.map(\.up),
        ]
        func add(_ sensors: SensorReadings) {
            readings.merge([.chip: sensors.chip, .gpu: sensors.gpu, .fan: sensors.fan.map(\.rpm), .power: sensors.gpuPower]) { $1 }
            fanMaximum = sensors.fan.value?.maximum ?? fanMaximum
        }
        let now = ContinuousClock.now, awake = SuspendingClock.now
        if lastMinute.map({ now - $0 >= .seconds(59) }) ?? true {
            lastMinute = now
            add(await sensorReader.readMinute())
        }
        if isDashboardOpen { add(await sensorReader.read(temperatures: .chipAndGPU)) }
        // One of the two clocks stops while the Mac sleeps.
        let slept = lastClocks.map { (now - $0.all) - (awake - $0.awake) > .seconds(10) } ?? false
        lastClocks = (awake, now)
        charts.add(readings, at: .now, afterSleep: slept)
    }

    private func noteApps(_ snapshot: SystemSnapshot) async {
        if let cpu = snapshot.cpu.value?.total { cpuSinceNote.append(cpu) }
        if let lastNote, .now - lastNote < AppHistory.interval - .seconds(1) { return }
        lastNote = .now
        let cpu = cpuSinceNote.isEmpty ? nil : cpuSinceNote.reduce(0, +) / Double(cpuSinceNote.count)
        cpuSinceNote = []
        // The first one has nothing to compare with, nor has the one after a sleep.
        guard let apps = await noteReader.read().value else { return }
        appHistory.add(AppHistory.worthNoting(apps).map { (AppOwner.path($0.pid) ?? $0.name, $0) }, cpu: cpu,
                       macWatts: await sensorReader.macPower().value, cores: ProcessInfo.processInfo.activeProcessorCount, at: .now - (AppHistory.interval / .seconds(1)) / 2)
    }

    /// Looks at the next 3 seconds, so an old reading can't mislead.
    public func findSlowness() {
        guard !isFindingSlowness else { return }
        isFindingSlowness = true
        slowTask = Task {
            // Readers of their own: sharing them would disturb the pages.
            let sampler = Sampler(), usage = AppUsageReader()
            _ = await (sampler.sample(), usage.read())
            try? await Task.sleep(for: .seconds(3))
            let (snapshot, apps) = await (sampler.sample(), usage.read())
            guard !Task.isCancelled else { return }
            slowAnswer = .find(in: snapshot, apps: apps, cores: ProcessInfo.processInfo.activeProcessorCount,
                               freeDisk: try? DiskSpace.read().free, diskLimit: UInt64(preferences.diskLimit) * 1_000_000_000,
                               minutes: { app, share in AppOwner.path(app.pid).map { appHistory.minutes($0, above: share) } ?? 0 })
            isFindingSlowness = false
        }
    }

    private func checkNotices(_ snapshot: SystemSnapshot) async {
        let wanted = preferences.notices
        noticeTimers = noticeTimers.filter { wanted.contains($0.key) }
        for notice in Notice.allCases where wanted.contains(notice) {
            let isProblem: Bool?
            var wait = Duration.zero, chip: Double?, freeDisk: UInt64?
            switch notice {
            case .temperature:
                // Every 10 s is enough for a minute's wait, and keeps it cheap.
                if let lastChipCheck, .now - lastChipCheck < .seconds(9) { continue }
                lastChipCheck = .now
                chip = await sensorReader.read(temperatures: .chip, fans: false, power: false).chip.value
                isProblem = chip.map { $0 > Double(preferences.temperatureLimit) }
                wait = .seconds(60)
            case .overheating: isProblem = snapshot.thermal.value.map { $0 == .serious || $0 == .critical }
            case .memory: isProblem = snapshot.pressure.value.map { $0 != .normal }
            case .cpu:
                isProblem = snapshot.cpu.value.map { $0.total > 0.9 }
                wait = .seconds(60 * preferences.busyMinutes)
            case .disk:
                freeDisk = try? DiskSpace.read().free
                isProblem = freeDisk.map { $0 < UInt64(preferences.diskLimit) * 1_000_000_000 }
            }
            if noticeTimers[notice, default: NoticeTimer()].isDue(isProblem, after: wait, at: .now) {
                Task { [chip, freeDisk] in await send(notice, chip: chip, freeDisk: freeDisk) }
            }
        }
    }

    private func send(_ notice: Notice, chip: Double?, freeDisk: UInt64?) async {
        var app: AppUsage?
        if notice != .memory, notice != .disk {
            // A reader of its own: sharing one would disturb the Apps page.
            let usage = AppUsageReader()
            _ = await usage.read()
            try? await Task.sleep(for: .seconds(2))
            app = await usage.read().value.flatMap(Calculator.busiest)
        }
        onNotice?(DueNotice(notice: notice, chip: chip, busiestApp: app, freeDisk: freeDisk))
    }

    private func readMenuBarSensors() async -> SensorReadings? {
        let items = preferences.menuBar
        guard !items.isDisjoint(with: [.temperature, .fan, .power]) else { return nil }
        return await sensorReader.read(temperatures: items.contains(.temperature) ? .chip : .none,
                                       fans: items.contains(.fan), power: items.contains(.power))
    }

    /// These readings cost more, and one asks a website, so only the page on screen gets them. Nil closes the panel.
    public func open(_ page: PanelPage?) {
        pageTasks.forEach { $0.cancel() }
        (networkDetails, topApps, publicIP, apps, sensors, diskSpace) = (nil, nil, nil, nil, nil, nil)
        (battery, batteryHealth, macPower, energyUse) = (nil, nil, nil, nil)
        (sleepBlockers, portPrograms, notStopped) = (nil, nil, [])
        sensorHistory = []
        slowTask?.cancel()
        (slowAnswer, isFindingSlowness) = (nil, false)
        pageTasks = switch page {
        case nil, .system: []
        case .apps: [repeating { store in
            let apps = await store.usage.read()
            if !Task.isCancelled { store.apps = apps }
        }, repeating { store in
            let blockers = await SleepBlockerReader.read()
            if !Task.isCancelled { store.sleepBlockers = blockers }
        }]
        case .sensors: [repeating { store in
            let sensors = await store.sensorReader.read()
            if !Task.isCancelled { store.record(sensors, at: .now) }
        }]
        case .network: networkTasks
        case .battery: [
            repeating { store in
                let (battery, power) = await (store.batteryReader.read(), store.sensorReader.macPower())
                if !Task.isCancelled { (store.battery, store.macPower, store.energyUse) = (battery, power, store.appHistory.energy(until: .now)) }
            },
            // Once is enough: it changes over months.
            Task {
                let health = await batteryReader.health()
                if !Task.isCancelled { batteryHealth = health }
            },
        ]
        case .dev: [repeating { store in
            let programs = await PortReader.read()
            if !Task.isCancelled { store.portPrograms = programs }
        }]
        case .disk: [repeating { store in store.diskSpace = Reading { () throws(ReadError) in try DiskSpace.read() } }]
        }
    }

    /// Goes on when the panel closes.
    public func stop(_ program: PortProgram) {
        guard stopping.insert(program.pid).inserted else { return }
        notStopped.remove(program.pid)
        Task {
            let isStopped = await PortReader.stop(program), programs = await PortReader.read()
            stopping.remove(program.pid)
            // The page may have closed in the meantime.
            guard portPrograms != nil else { return }
            portPrograms = programs
            if !isStopped { notStopped.insert(program.pid) }
        }
    }

    /// Goes on when the panel closes, since macOS may close it to ask for access.
    public func analyseDisk() {
        guard diskScan == nil, !isCleaning else { return }
        let scan = DiskScan()
        diskScan = scan
        diskProgress = scan.progress
        let updates = Task {
            while !Task.isCancelled {
                diskProgress = scan.progress
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        Task {
            let result = await scan.run()
            updates.cancel()
            (diskScan, diskProgress) = (nil, nil)
            guard let result else { return }
            (diskAnalysis, cleanup) = (result, result.value?.cleanup ?? [])
            onAnalysis?()
        }
    }

    public func stopAnalysis() { diskScan?.cancel() }

    /// Only after the user chose these and confirmed.
    public func moveToTrash(_ ids: Set<String>, running: [RunningApp]) async {
        guard !isCleaning, diskScan == nil else { return }
        isCleaning = true
        defer { isCleaning = false }
        let items = cleanup.filter { ids.contains($0.id) }
        // Off the main thread: moving a big folder can take a moment.
        let results = await Task.detached {
            items.map { item in (item, Reading { () throws(ReadError) in try Cleaner.trash(item, running: running) }) }
        }.value
        trashed = results.compactMap(\.1.value)
        cleanupProblems = results.compactMap { item, result in result.reason.map { CleanupProblem(item: item, reason: $0) } }
        let gone = Set(trashed.map(\.item.id))
        cleanup.removeAll { gone.contains($0.id) }
    }

    public func undoCleanup() async {
        guard !isCleaning, diskScan == nil else { return }
        isCleaning = true
        defer { isCleaning = false }
        let items = trashed
        let results = await Task.detached {
            items.map { trashed in (trashed.item, Reading { () throws(ReadError) in try Cleaner.putBack(trashed) }) }
        }.value
        trashed = []
        cleanupProblems = results.compactMap { item, result in result.reason.map { CleanupProblem(item: item, reason: $0) } }
        let back = results.filter { $0.1.reason == nil }.map(\.0), known = Set(cleanup.map(\.id))
        cleanup = (cleanup + back.filter { !known.contains($0.id) }).sorted { $0.bytes > $1.bytes }
    }

    // Separate tasks: a slow lookup or a stuck tool must not hold up the others.
    private var networkTasks: [Task<Void, Never>] {
        [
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

    private func repeating(_ body: @escaping @MainActor (Store) async -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled, let self {
                await body(self)
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    /// The graph's lines: a failed reading or a long pause (such as sleep) starts a new one.
    /// The pause is longer than two of the slowest refreshes.
    public nonisolated static func segments(_ history: [HistoryPoint], _ value: (HistoryPoint) -> Double?) -> [[(time: ContinuousClock.Instant, value: Double)]] {
        var segments: [[(time: ContinuousClock.Instant, value: Double)]] = []
        var open = false
        for point in history {
            guard let value = value(point) else { open = false; continue }
            if open, let last = segments.last?.last, point.time - last.time <= .milliseconds(12_500) {
                segments[segments.count - 1].append((point.time, value))
            } else {
                segments.append([(point.time, value)])
            }
            open = true
        }
        return segments
    }

    private func record(_ readings: SensorReadings, at time: ContinuousClock.Instant) {
        sensors = readings
        sensorHistory.removeAll { $0.time < time - Self.historyLength }
        sensorHistory.append(HistoryPoint(time: time, temperatures: Temperatures(chip: readings.chip.value, gpu: readings.gpu.value)))
    }

    func record(_ snapshot: SystemSnapshot, at time: ContinuousClock.Instant) {
        self.snapshot = snapshot
        history.removeAll { $0.time < time - Self.historyLength }
        history.append(HistoryPoint(time: time, cpu: snapshot.cpu.value?.total, network: snapshot.network.value))
        onSample?(snapshot)
    }
}
