import Darwin
import Foundation
import os
import Testing
@testable import MonitorCore

@Suite struct DiagnosisTests {
    // MARK: Activity

    private let report = """
    Analysis of sampling busy (pid 9) every 1 millisecond
    Call graph:
        1000 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
        + 1000 start  (in dyld) + 6652  [0x188e50f90]
        +   700 main  (in busy) + 40  [0x1022f85b0]
        +   ! 600 resize(int, int)  (in busy) + 36,40,...  [0x1022f851c,0x1022f8520,...]
        +   ! 100 ???  (in addon.node)  load address 0x1 + 0x2  [0x3]
        +   300 mach_msg2_trap  (in libsystem_kernel.dylib) + 8  [0x188ee4308]
        1000 Thread_2: worker
        + 1000 thread_start  (in libsystem_pthread.dylib) + 8  [0x188f20cd0]
        +   990 __semwait_signal  (in libsystem_kernel.dylib) + 8  [0x188ee4308]
        +   10 resize(int, int)  (in busy) + 36  [0x1022f851c]
        500 Thread_3
          500 __workq_kernreturn  (in libsystem_kernel.dylib) + 8  [0x188ee4308]

    Total number in stack (recursive counted multiple, when >=5):
            9 start  (in dyld)
    """

    @Test func readsARecording() throws {
        let activity = try #require(ActivityReport(report))
        #expect(activity.busy == 0.7 && activity.isMainBusiest && activity.threadCount == 3)
        #expect(activity.functions == [.init(name: "resize(int, int)", library: "busy", share: 0.61), .init(name: "Unnamed code", library: "addon.node", share: 0.1)])
        #expect(activity.threads.map(\.name) == ["Main thread", "worker"])
        #expect(activity.waits.first == .init(wait: .event, threads: 2, share: 0.4))
        #expect(ActivityReport("") == nil)
        #expect(ActivityReport("Call graph:\n\n") == nil)
    }

    private func start(_ arguments: [String], in folder: URL? = nil) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        process.standardOutput = FileHandle.nullDevice
        if let folder { process.currentDirectoryURL = folder }
        try process.run()
        return process
    }

    private func row(_ pid: Int32) async throws -> ProcessRow { try #require(await ProcessReader().read().value?.first { $0.pid == pid }) }

    @Test @MainActor func recordsABusyAndAnIdleProcess() async throws {
        let busy = try start(["/usr/bin/yes"]), idle = try start(["/bin/sleep", "30"])
        defer { [busy, idle].forEach { kill($0.processIdentifier, SIGKILL) } }
        try await Task.sleep(for: .milliseconds(200))
        let first = ActivityRecorder(), second = ActivityRecorder(), rows = (try await row(busy.processIdentifier), try await row(idle.processIdentifier))
        async let one: Void = first.record(rows.0)
        async let two: Void = second.record(rows.1)
        _ = await (one, two)
        guard case .done(let work, _) = first.state, case .done(let rest, _) = second.state else { Issue.record("\(first.state) \(second.state)"); return }
        #expect(work.busy > 0.5)
        #expect(rest.busy < 0.05 && rest.waits.first?.wait == .timer)
    }

    @Test @MainActor func cancellingARecordingLeavesTheProcessRunning() async throws {
        let busy = try start(["/usr/bin/yes"])
        defer { kill(busy.processIdentifier, SIGKILL) }
        try await Task.sleep(for: .milliseconds(200))
        let row = try await row(busy.processIdentifier), recorder = ActivityRecorder()
        for wait in [10, 300, 700, 1_100] {
            let task = Task { await recorder.record(row) }
            try await Task.sleep(for: .milliseconds(wait))
            task.cancel()
            await task.value
            #expect(recorder.state == .ready)
            func used() -> UInt64 { ProcessReader.usage(row.pid)?.ri_user_time ?? 0 }
            let before = used()
            try await Task.sleep(for: .milliseconds(200))
            #expect(used() > before, "stopped for good after \(wait) ms")
        }
        kill(row.pid, SIGSTOP)
        try await Task.sleep(for: .milliseconds(100))
        await recorder.record(row)
        #expect(recorder.state == .failed("It is paused, so it does nothing. Resume it first"))
        kill(row.pid, SIGKILL)
        busy.waitUntilExit()
        await recorder.record(row)
        #expect(recorder.state == .failed("It had already ended"))
    }

    // MARK: Who uses it

    @Test func understandsWhatWasTyped() {
        #expect(UseFinder.Target(" 3000 ") == .port(3000))
        #expect(UseFinder.Target(":3000") == .port(3000))
        #expect(UseFinder.Target("70000") == .missing)
        #expect(UseFinder.Target("0") == .missing)
        #expect(UseFinder.Target("") == .missing)
        #expect(UseFinder.Target("notes.txt") == .missing)
        #expect(UseFinder.Target("/tmp/") == .path("/private/tmp", isFolder: true))
        #expect(UseFinder.Target("/bin/ls") == .path("/bin/ls", isFolder: false))
        #expect(UseFinder.isInside("/a/bc", "/a/b") == false && UseFinder.isInside("/a/b/c", "/a/b") && UseFinder.isInside("/a", "/"))
    }

    @Test func readsPorts() {
        let lines = """
        ,state,
        node.3977,,
        tcp4 127.0.0.1:3000<->*:*,Listen,
        tcp6 ::1.3000<->::1.5000,Established,
        My App. Helper.12,,
        tcp6 *.3000<->*.*,Listen,
        tcp4 *:3000<->*:*,Listen,
        tcp4 10.0.0.1:50000<->10.0.0.2:3000,Established,
        other.5,,
        tcp4 *:13000<->*:*,Listen,
        mDNSResponder.693,,
        udp4 *:3000<->*:*,,
        quic4 10.0.0.1:3000<->10.0.0.2:443,,
        udp6 *.3000<->*.*,,
        """
        #expect(UseFinder.ports(lines, 3000).map { "\($0.0) \($0.1)" } == [
            "3977 Waits on 127.0.0.1:3000 (TCP)", "3977 Connected from [::1]:3000 to [::1]:5000 (TCP)", "12 Waits on Any:3000 (TCP)", "693 Waits on Any:3000 (UDP)",
            "693 Connected from 10.0.0.1:3000 to 10.0.0.2:443 (QUIC)"])
    }

    @Test func findsWhoUsesAFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appendingPathComponent("tool"), file = folder.appendingPathComponent("a.txt")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: tool)
        // macOS stops a copy of its own tools that still has Apple's signature.
        let signing = try start(["/usr/bin/codesign", "-f", "-s", "-", tool.path])
        signing.waitUntilExit()
        let shell = try start(["/bin/sh", "-c", "exec 3>a.txt; exec 4<a.txt; while :; do /bin/sleep 0.2; done"], in: folder), runs = try start([tool.path, "30"])
        defer { [shell, runs].forEach { kill($0.processIdentifier, SIGKILL) } }
        try await Task.sleep(for: .milliseconds(300))
        func find(_ url: URL) async -> [ProcessUse] { await UseFinder.find(UseFinder.Target(url.path)).value ?? [] }
        let inFolder = await find(folder)
        #expect(inFolder.filter { $0.pid == shell.processIdentifier }.map(\.how) == ["Has 1 file open in it, 1 for writing", "Works in this folder"])
        #expect(inFolder.filter { $0.pid == runs.processIdentifier }.map(\.how) == ["Runs from it"])
        #expect(await find(file).first { $0.pid == shell.processIdentifier }?.how == "Has it open for reading and writing")
        #expect(await find(tool).map(\.how) == ["Runs it"])
    }

    @Test func findsAFileInMemory() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 50_000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let descriptor = open(file.path, O_RDONLY), memory = mmap(nil, 50_000, PROT_READ, MAP_PRIVATE, descriptor, 0)
        close(descriptor)
        defer { munmap(memory, 50_000) }
        #expect(await UseFinder.find(UseFinder.Target(file.path)).value?.map(\.how) == ["Has it in memory"])
    }

    @Test func findsWhoWaitsOnAPort() async throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        (address.sin_family, address.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, size); _ = listen(listener, 1); _ = getsockname(listener, $0, &size) } }
        let port = UInt16(bigEndian: address.sin_port)
        #expect(await UseFinder.find(.port(port)).value?.contains { $0.pid == getpid() && $0.how == "Waits on 127.0.0.1:\(port) (TCP)" } == true)
    }

    // MARK: Timeline

    @Test func describesEndings() {
        func event(_ kind: ProcessEvent.Kind) -> ProcessEvent { ProcessEvent(id: 1, time: .now, pid: 2, name: "a", path: "", user: "me", kind: kind) }
        func ended(_ status: Int, _ ran: Double? = 12) -> ProcessEvent { event(.ended(ProcessEvent.ending(status), ran: ran)) }
        #expect(ended(0).details == "Ran for 12 s" && !ended(0).isWarning)
        #expect(ended(0, nil).details == "Without an error")
        #expect(ended(3 << 8).details == "Error code 3, ran for 12 s" && ended(3 << 8).isWarning)
        #expect(ended(9, 200).details == "Stopped by force, ran for 3 min" && ended(9).isWarning)
        #expect(ended(15).details == "Asked to stop, ran for 12 s" && !ended(15).isWarning)
        #expect(ended(11).details == "Crashed, ran for 12 s" && ended(11).isWarning)
        #expect(event(.started(by: "zsh (9)")).details == "Started by zsh (9)")
        #expect(event(.ended(.unknown, ran: nil)).details == "Ended since the last refresh")
    }

    @Test func noticesBriefProcessesAndTheirErrors() async throws {
        let shell = try start(["/bin/sh", "-c", "sleep 0.8; i=0; while [ $i -lt 20 ]; do /bin/sleep 0.03; i=$((i+1)); done; /bin/sh -c 'sleep 0.03; exit 7'; sleep 20"])
        defer { kill(shell.processIdentifier, SIGKILL) }
        let latest = OSAllocatedUnfairLock(initialState: [ProcessEvent]())
        let watcher = ProcessWatcher { events in latest.withLock { $0 = events } }
        // Slow Macs, such as GitHub's, need longer.
        let limit = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < limit, !latest.withLock({ $0.contains { $0.details.hasPrefix("Error code 7") } }) {
            try await Task.sleep(for: .milliseconds(100))
        }
        let by = "sh (\(shell.processIdentifier))", events = latest.withLock { $0 }
        let started = events.filter { $0.details.hasSuffix("(\(shell.processIdentifier))") }
        #expect(started.count(where: { $0.path == "/bin/sleep" }) >= 20, "started by \(by)")
        let pids = Set(started.map(\.pid))
        #expect(events.count { !$0.isStart && pids.contains($0.pid) } >= 20)
        #expect(events.contains { pids.contains($0.pid) && $0.kind != .started(by: nil) && $0.details.hasPrefix("Error code 7") })
        #expect(events.map(\.time) == events.map(\.time).sorted(by: >))
        #expect(!events.contains { $0.details.contains("(\(getpid()))") }, "not this app's own tools")
        watcher.clear()
        try await Task.sleep(for: .milliseconds(500))
        #expect(latest.withLock { $0 }.count < events.count)
    }
}
