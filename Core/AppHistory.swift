import Foundation

/// The busiest and biggest apps over about 30 seconds.
public struct AppNote: Sendable, Equatable {
    public struct App: Sendable, Equatable {
        /// Of its program, since the app may have quit when someone asks.
        public let path: String
        /// Of the whole processor, from 0 to 1, unlike the Apps page where 1 is a core.
        public let share: Double
        public let memory: UInt64
        /// Only what the processor used for it.
        public let watts: Double

        /// "/Applications/Xcode.app", or nil for a program without a bundle.
        public var bundle: String? {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            return parts.lastIndex { $0.hasSuffix(".app") }.map { parts[...$0].joined(separator: "/") }
        }

        public var name: String { String((bundle?.dropLast(4) ?? path[...]).split(separator: "/").last ?? "Unknown app") }
    }

    /// The middle of the 30 seconds.
    public let time: Date
    /// Use of the whole processor, measured apart from the apps. Nil when it couldn't be read.
    public let cpu: Double?
    /// The whole Mac, at the end of the 30 seconds. Nil when it couldn't be read.
    public let macWatts: Double?
    public let apps: [App]
}

/// Averages of the last hour.
public struct EnergyUse: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let app: AppNote.App
        public let watts: Double
    }

    public let rows: [Row]
    /// The rest of the Mac: the screen, the GPU, macOS and smaller apps.
    public let others: Reading<Double>
    public let minutes: Int
}

/// What the Dashboard says about one moment.
public struct Explanation: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        /// Nil for all that macOS doesn't show per app.
        public let app: AppNote.App?
        public let value: String
    }

    public let headline: String
    public var rows: [Row] = []
    public var detail: String?

    public init(headline: String, rows: [Row] = [], detail: String? = nil) {
        (self.headline, self.rows, self.detail) = (headline, rows, detail)
    }
}

/// A day of notes, in memory only.
public struct AppHistory: Sendable {
    public static let interval: Duration = .seconds(30)
    /// Smaller apps are left out, unless they are among the busiest.
    static let smallest: UInt64 = 500 << 20
    private static let growth: UInt64 = 1 << 30

    public private(set) var notes: [AppNote] = []
    /// The same path in 2,880 notes is kept once.
    private var paths: Set<String> = []

    public init() {}

    static func worthNoting(_ apps: [AppUsage]) -> [AppUsage] {
        let busiest = Calculator.top(apps, by: \.cpu, count: 3).filter { $0.cpu >= 0.01 }
        let hungriest = Calculator.top(apps, by: \.watts, count: 5).filter { $0.watts >= 0.01 }
        let chosen = Set((busiest + hungriest).map(\.pid))
        return apps.filter { $0.memory >= smallest || chosen.contains($0.pid) }
    }

    mutating func add(_ apps: [(path: String, usage: AppUsage)], cpu: Double?, macWatts: Double? = nil, cores: Int, at time: Date) {
        // Also drops what lies in the future after the clock was set back.
        notes.removeAll { $0.time >= time || time.timeIntervalSince($0.time) > ChartRange.day.length }
        notes.append(AppNote(time: time, cpu: cpu, macWatts: macWatts, apps: apps.map {
            AppNote.App(path: paths.insert($0.path).memberAfterInsert, share: $0.usage.cpu / Double(cores), memory: $0.usage.memory,
                        watts: $0.usage.watts)
        }))
    }

    /// The busiest note around a click, because a click rarely hits a spike exactly.
    private func busiest(at time: Date, _ range: ChartRange) -> AppNote? {
        let reach = max(30, range.bucket * 0.75)
        return notes.filter { abs($0.time.timeIntervalSince(time)) <= reach }.max { ($0.cpu ?? 0) < ($1.cpu ?? 0) }
    }

    private func nearest(_ time: Date) -> AppNote? {
        notes.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
            .flatMap { abs($0.time.timeIntervalSince(time)) <= 60 ? $0 : nil }
    }

    /// Nil when nothing was noted then.
    public func processor(at time: Date, _ range: ChartRange) -> Explanation? {
        guard let note = busiest(at: time, range) else { return nil }
        guard let cpu = note.cpu else { return Explanation(headline: "Processor use couldn't be read then") }
        let top = note.apps.filter { $0.share > 0 }.sorted { $0.share > $1.share }.prefix(3)
        guard cpu >= 0.3 else {
            return Explanation(headline: "The processor was not busy",
                               detail: top.first.map { "The busiest app, \($0.name), used \(Format.appPercent($0.share)) of it." })
        }
        let others = max(0, cpu - top.reduce(0) { $0 + $1.share })
        let headline = if let first = top.first, first.share >= 0.5 { "\(first.name) used most of the processor" }
            else if let first = top.first, first.share >= others / 2 { "\(first.name) was the busiest app" }
            else { "Mostly macOS and short tasks" }
        return Explanation(headline: headline,
                           rows: top.map { .init(app: $0, value: Format.appPercent($0.share)) } + [.init(app: nil, value: Format.appPercent(others))],
                           detail: "Processor use, \(Format.percent(cpu)) in all, averaged over 30 seconds.")
    }

    public func memory(at time: Date) -> Explanation? {
        guard let note = nearest(time) else { return nil }
        let before = nearest(note.time - 600).flatMap { $0.time < note.time - 500 ? $0 : nil }
        func grown(_ app: AppNote.App) -> UInt64? {
            guard let old = before?.apps.first(where: { $0.path == app.path }) else { return nil }
            return app.memory > old.memory ? app.memory - old.memory : 0
        }
        let apps = note.apps.filter { $0.memory >= Self.smallest }.sorted { $0.memory > $1.memory }
        // An app that wasn't noted before was smaller than `smallest`, so it grew by at least the rest.
        let grower = before == nil ? nil : apps
            .map { ($0, grown($0) ?? $0.memory - Self.smallest) }.filter { $0.1 >= Self.growth }.max { $0.1 < $1.1 }?.0
        var shown = Array(apps.prefix(3))
        if let grower, !shown.contains(grower) { shown[2] = grower }
        let headline = if let grower {
            grown(grower).map { "\(grower.name) took \(Format.gigabytes($0)) more in 10 minutes" } ?? "\(grower.name) grew to \(Format.gigabytes(grower.memory)) in 10 minutes"
        } else { before == nil ? "The biggest apps then" : "No app grew much in 10 minutes" }
        return Explanation(headline: headline, rows: shown.map { app in
            let growth = grown(app).flatMap { $0 >= 100 << 20 ? "  +\(Format.gigabytes($0))" : nil } ?? ""
            return .init(app: app, value: Format.gigabytes(app.memory) + growth)
        })
    }

    /// Nil before the first note.
    func energy(until now: Date) -> EnergyUse? {
        let hour = notes.filter { now.timeIntervalSince($0.time) <= 3600 }
        guard let last = hour.last else { return nil }
        var apps: [String: (app: AppNote.App, sum: Double)] = [:]
        for app in hour.lazy.flatMap(\.apps) { apps[app.path] = (app, (apps[app.path]?.sum ?? 0) + app.watts) }
        let rows = apps.values.map { EnergyUse.Row(app: $0.app, watts: $0.sum / Double(hour.count)) }
            .filter { $0.watts >= 0.01 }.sorted { ($0.watts, $1.app.path) > ($1.watts, $0.app.path) }.prefix(3)
        let mac = hour.compactMap(\.macWatts)
        let others: Reading<Double> = mac.isEmpty ? .unavailable("This Mac doesn't report its whole power")
            : .value(max(0, mac.reduce(0, +) / Double(mac.count) - rows.reduce(0) { $0 + $1.watts }))
        return EnergyUse(rows: Array(rows), others: others, minutes: Int((last.time.timeIntervalSince(hour[0].time) + 30) / 60))
    }

    /// Whole minutes until now that an app has used at least this much.
    func minutes(_ path: String, above share: Double) -> Int {
        let busy = notes.reversed().prefix { $0.apps.contains { $0.path == path && $0.share >= share } }
        guard let first = busy.last, let last = notes.last else { return 0 }
        return Int((last.time.timeIntervalSince(first.time) + 30) / 60)
    }
}
