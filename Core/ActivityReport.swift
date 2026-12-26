import Darwin
import Foundation
import os

/// Where a process spent its time while it was recorded.
public struct ActivityReport: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        public let name, library: String
        /// Of the recorded time. 1 is one thread that never waited.
        public let share: Double
    }

    public enum Wait: String, Sendable, CaseIterable {
        case event = "A message or event", timer = "A timer", thread = "Another thread", data = "Data from a file or program"
    }

    public struct Waiting: Sendable, Equatable {
        public let wait: Wait
        public let threads: Int
        public let share: Double
    }

    /// Busiest first. Those that only waited are left out.
    public let functions, threads: [Part]
    /// What the threads mostly waited for.
    public let waits: [Waiting]
    public let threadCount: Int
    public let isMainBusiest: Bool

    /// Of its busiest thread.
    public var busy: Double { threads.first?.share ?? 0 }

    static let unnamed = "Unnamed code"
    private struct Function: Hashable { let name, library: String }

    /// The functions that wait, all from macOS's kernel library.
    private static func wait(_ name: String, _ library: String) -> Wait? {
        guard library == "libsystem_kernel.dylib" else { return nil }
        let name = name.replacing("_nocancel", with: "")
        return switch name {
        case "__semwait_signal", "mach_wait_until": .timer
        case "mach_msg2_trap", "mach_msg_trap", "mach_msg_overwrite_trap", "__workq_kernreturn", "kevent", "kevent64", "kevent_qos", "kevent_id", "__kevent", "__select", "poll",
             "__pselect", "__sigwait", "__sigsuspend", "__wait4", "__accept": .event
        case "__psynch_cvwait", "__psynch_mutexwait", "__psynch_rw_rdlock", "__psynch_rw_wrlock", "__ulock_wait", "__ulock_wait2",
             "semaphore_wait_trap", "semaphore_timedwait_trap", "semaphore_wait_signal_trap": .thread
        case "read", "__read", "pread", "__pread", "readv", "__recvfrom", "__recvmsg": .data
        default: nil
        }
    }

    /// Reads the "Call graph" of macOS's `sample`: one line per function, moved right under its caller, with how often it was seen.
    init?(_ report: String) {
        struct Thread { var name: String, count: Int, busy = 0, waits: [Wait: Int] = [:] }
        var threads: [Thread] = [], functions: [Function: Int] = [:]
        var open: [(column: Int, count: Int, below: Int, function: Function)] = []

        // What isn't in the functions it called is its own time.
        func close(downTo column: Int) {
            while let last = open.last, last.column >= column {
                open.removeLast()
                let own = last.count - last.below
                guard own > 0, !threads.isEmpty else { continue }
                if let wait = Self.wait(last.function.name, last.function.library) {
                    threads[threads.count - 1].waits[wait, default: 0] += own
                } else {
                    threads[threads.count - 1].busy += own
                    functions[last.function, default: 0] += own
                }
            }
        }

        guard let start = report.range(of: "Call graph:\n") else { return nil }
        for line in report[start.upperBound...].split(separator: "\n", omittingEmptySubsequences: false) {
            guard !line.isEmpty else { break }
            guard let first = line.firstIndex(where: \.isNumber) else { continue }
            let column = line.distance(from: line.startIndex, to: first), parts = line[first...].split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let count = Int(parts[0]) else { continue }
            let text = parts[1].trimmingCharacters(in: .whitespaces)
            close(downTo: column)
            if open.isEmpty, text.hasPrefix("Thread_") {
                threads.append(Thread(name: Self.threadName(text), count: count))
                continue
            }
            if !open.isEmpty { open[open.count - 1].below += count }
            open.append((column, count, 0, Self.function(text)))
        }
        close(downTo: 0)
        guard let total = threads.map(\.count).max(), total > 0 else { return nil }

        func share(_ count: Int) -> Double { Double(count) / Double(total) }
        let mainName = "Main thread"
        // macOS lists the main thread first.
        threads[0].name = mainName
        threadCount = threads.count
        self.threads = threads.filter { $0.busy > 0 }.map { Part(name: $0.name, library: "", share: share($0.busy)) }.sorted { $0.share > $1.share }
        self.functions = functions.map { Part(name: $0.key.name, library: $0.key.library, share: share($0.value)) }
            .sorted { ($1.share, $0.name) < ($0.share, $1.name) }
        isMainBusiest = self.threads.first?.name == mainName
        let mostly = threads.compactMap { thread in thread.waits.max { $0.value < $1.value }.map { (wait: $0.key, share: share($0.value)) } }
        waits = Wait.allCases.compactMap { wait in
            let shares = mostly.filter { $0.wait == wait }.map(\.share)
            return shares.isEmpty ? nil : Waiting(wait: wait, threads: shares.count, share: shares.reduce(0, +) / Double(shares.count))
        }.sorted { $0.threads > $1.threads }
    }

    /// "Thread_123: worker", "Thread_123   DispatchQueue_7: com.example.save  (serial)" or only "Thread_123".
    private static func threadName(_ text: String) -> String {
        guard let colon = text.range(of: ": ") else { return "Unnamed thread" }
        let name = text[colon.upperBound...].replacing(/\ +\((serial|concurrent)\)$/, with: "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Unnamed thread" : name
    }

    /// "read_list  (in busy) + 36,40  [0x1022f8554]". One without a name is "???".
    private static func function(_ text: String) -> Function {
        let name = text.range(of: "  ").map { String(text[..<$0.lowerBound]) } ?? text
        let library = text.range(of: "  (in ").flatMap { start in text[start.upperBound...].firstIndex(of: ")").map { String(text[start.upperBound..<$0]) } } ?? ""
        return Function(name: name.hasPrefix("???") ? unnamed : name, library: library)
    }
}

/// Records one process when asked to.
@MainActor @Observable
public final class ActivityRecorder {
    public enum State: Sendable, Equatable {
        case ready, recording, naming
        case done(ActivityReport, Date)
        case failed(String)
    }

    public nonisolated static let seconds = 3
    public private(set) var state = State.ready

    public init() {}

    /// Cancel the task to stop it.
    public func record(_ row: ProcessRow) async {
        guard ProcessControl.isRunning(row) else { return state = .failed("It had already ended") }
        // Its threads would all look busy, stopped halfway.
        guard !ProcessControl.isPaused(row) else { return state = .failed("It is paused, so it does nothing. Resume it first") }
        state = .recording
        let phase = Task {
            try await Task.sleep(for: .seconds(Self.seconds))
            state = .naming
        }
        defer { phase.cancel() }
        let report: ActivityReport?
        if row.uid == getuid() {
            report = await Self.sample(row.pid)
        } else {
            let text: String? = await Admin.ask(.record(pid: row.pid), timeout: 100)
            report = text.flatMap(ActivityReport.init)
        }
        if Task.isCancelled {
            state = .ready
        } else if let report {
            state = .done(report, .now)
        } else {
            state = .failed(ProcessControl.isRunning(row) ? "macOS could not record it" : "It ended before the recording was done")
        }
    }

    private nonisolated static func sample(_ pid: Int32) async -> ActivityReport? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        // The process number of `sample`: 0 when it isn't running.
        let running = OSAllocatedUnfairLock(initialState: Int32(0))
        let stop: @Sendable () -> Void = { running.withLock { if $0 > 0 { kill($0, SIGTERM) } } }
        let status: Int32 = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                process.arguments = [String(pid), String(seconds), "-mayDie", "-file", file.path]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.terminationHandler = {
                    running.withLock { $0 = 0 }
                    continuation.resume(returning: $0.terminationReason == .exit ? $0.terminationStatus : -1)
                }
                do { try process.run() } catch { return continuation.resume(returning: -1) }
                running.withLock { $0 = process.isRunning ? process.processIdentifier : 0 }
                if Task.isCancelled { stop() }
                // Names can take long, but not this long.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 90, execute: stop)
            }
        } onCancel: {
            stop()
        }
        guard status == 0, !Task.isCancelled else { return nil }
        return (try? String(contentsOf: file, encoding: .utf8)).flatMap(ActivityReport.init)
    }
}
