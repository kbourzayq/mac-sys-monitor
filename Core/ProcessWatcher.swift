import Darwin
import Foundation

/// A process that started or ended.
public struct ProcessEvent: Sendable, Equatable, Identifiable {
    public enum Ending: Sendable, Equatable {
        case code(Int32), signal(Int32)
        /// macOS tells only that it is gone.
        case unknown
    }

    public enum Kind: Sendable, Equatable {
        case started(by: String?)
        case ended(Ending, ran: Double?)
    }

    public let id: Int
    public let time: Date
    public let pid: Int32
    public internal(set) var name, path: String
    public let user: String
    public let kind: Kind

    public var isStart: Bool { if case .started = kind { true } else { false } }

    public var isWarning: Bool {
        switch kind {
        case .ended(.code(let code), _): code != 0
        case .ended(.signal(let signal), _): Self.crashes.contains(signal) || signal == SIGKILL
        default: false
        }
    }

    private static let crashes = [SIGILL, SIGTRAP, SIGABRT, SIGBUS, SIGFPE, SIGSEGV, SIGSYS]

    public var details: String {
        switch kind {
        case .started(let launcher): return launcher.map { "Started by \($0)" } ?? "What started it is not running"
        case .ended(let ending, let ran):
            let time = ran.map { "ran for \(Format.runTime($0))" }
            let how: String? = switch ending {
            case .code(0): nil
            case .code(let code): "Error code \(code)"
            case .signal(SIGKILL): "Stopped by force"
            case .signal(SIGTERM): "Asked to stop"
            case .signal(let signal): Self.crashes.contains(signal) ? "Crashed" : "Interrupted"
            case .unknown: "Ended since the last refresh"
            }
            return how.map { [$0, time].compactMap { $0 }.joined(separator: ", ") } ?? time.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Without an error"
        }
    }

    /// What the kernel gives when a process ends, as for `wait`.
    static func ending(_ status: Int) -> Ending {
        let signal = Int32(status & 0x7F)
        return signal == 0 ? .code(Int32(status >> 8 & 0xFF)) : .signal(signal)
    }
}

/// Notices processes that start and end. The user's own tell at once, the others at each refresh.
final class ProcessWatcher: @unchecked Sendable {
    // Everything here is only touched on this queue.
    private let queue = DispatchQueue(label: "process-watcher", qos: .utility)
    private let events = kqueue()
    private let source: any DispatchSourceRead
    private let onChange: @Sendable ([ProcessEvent]) -> Void
    private var known: [Int32: Known] = [:]
    private var users: [UInt32: String] = [:]
    /// Newest first.
    private var timeline: [ProcessEvent] = []
    private var nextID = 0
    private var isTelling = false
    static let limit = 500

    private struct Known {
        var name, path: String
        let uid: UInt32
        let parent: Int32
        let started: Date?
        var isWatched = false
        var event: Int?
    }

    init(onChange: @escaping @Sendable ([ProcessEvent]) -> Void) {
        self.onChange = onChange
        source = DispatchSource.makeReadSource(fileDescriptor: events, queue: queue)
        source.setEventHandler { [weak self] in self?.drain() }
        let events = events
        source.setCancelHandler { close(events) }
        source.resume()
        // Those that already run are no news.
        queue.async { [weak self] in self?.lookForNew(isFirst: true) }
    }

    deinit { source.cancel() }

    func refresh() {
        queue.async { [weak self] in
            guard let self else { return }
            for (pid, process) in known where !process.isWatched && kill(pid, 0) != 0 && errno == ESRCH { ended(pid, .unknown) }
            lookForNew()
        }
    }

    func clear() {
        queue.async { [weak self] in
            self?.timeline = []
            self?.tell()
        }
    }

    // MARK: On the queue

    private func drain() {
        var isForked = false
        while true {
            var batch = Array(repeating: kevent(), count: 64), now = timespec()
            let count = kevent(events, nil, 0, &batch, 64, &now)
            guard count > 0 else { break }
            for event in batch.prefix(Int(count)) {
                let pid = Int32(event.ident)
                if event.fflags & UInt32(NOTE_FORK) != 0 { isForked = true }
                if event.fflags & UInt32(NOTE_EXEC) != 0 { rename(pid) }
                if event.fflags & UInt32(NOTE_EXIT) != 0 { ended(pid, ProcessEvent.ending(event.data)) }
            }
        }
        if isForked { lookForNew() }
    }

    private func lookForNew(isFirst: Bool = false) {
        var pids = [pid_t](repeating: 0, count: known.count + 1_000)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 && known[pid] == nil {
            // Before reading its name, so that a change of program after that is noticed.
            let isWatched = watch(pid)
            // Not the tools this app runs itself.
            guard var process = describe(pid), process.parent != getpid() else { continue }
            process.isWatched = isWatched
            if !isFirst {
                let launcher = known[process.parent] ?? describe(process.parent)
                process.event = add(process, pid, process.started ?? .now, .started(by: launcher.map { "\($0.name) (\(process.parent))" }))
            }
            known[pid] = process
        }
    }

    private func watch(_ pid: Int32) -> Bool {
        guard pid != getpid() else { return false }
        var event = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_CLEAR),
                           fflags: UInt32(NOTE_FORK) | UInt32(NOTE_EXEC) | UInt32(NOTE_EXIT) | UInt32(bitPattern: NOTE_EXITSTATUS), data: 0, udata: nil)
        return kevent(events, &event, 1, nil, 0, nil) == 0
    }

    private func describe(_ pid: Int32) -> Known? {
        guard let info = ProcessReader.info(pid) else { return nil }
        let path = AppOwner.path(pid) ?? ""
        let name = path.split(separator: "/").last.map(String.init) ?? withUnsafeBytes(of: info.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return Known(name: name, path: path, uid: info.pbsi_uid, parent: Int32(truncatingIfNeeded: info.pbsi_ppid), started: PortReader.info(pid).map(PortReader.started))
    }

    /// A new process is a copy of what started it, until it becomes its own program.
    private func rename(_ pid: Int32) {
        guard let new = describe(pid), let old = known[pid], new.path != old.path else { return }
        known[pid]?.name = new.name
        known[pid]?.path = new.path
        guard let index = timeline.firstIndex(where: { $0.id == old.event }) else { return }
        (timeline[index].name, timeline[index].path) = (new.name, new.path)
        tell()
    }

    private func ended(_ pid: Int32, _ ending: ProcessEvent.Ending) {
        guard let process = known.removeValue(forKey: pid) else { return }
        add(process, pid, .now, .ended(ending, ran: process.started.map { max(0, -$0.timeIntervalSinceNow) }))
    }

    @discardableResult private func add(_ process: Known, _ pid: Int32, _ time: Date, _ kind: ProcessEvent.Kind) -> Int {
        nextID += 1
        let user = users[process.uid] ?? getpwuid(process.uid).map { String(cString: $0.pointee.pw_name) } ?? String(process.uid)
        users[process.uid] = user
        let event = ProcessEvent(id: nextID, time: time, pid: pid, name: process.name, path: process.path, user: user, kind: kind)
        timeline.insert(event, at: timeline.firstIndex { $0.time <= time } ?? timeline.count)
        if timeline.count > Self.limit { timeline.removeLast() }
        tell()
        return nextID
    }

    /// A build can start hundreds a second, so they are told in groups.
    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            isTelling = false
            onChange(timeline)
        }
    }
}
