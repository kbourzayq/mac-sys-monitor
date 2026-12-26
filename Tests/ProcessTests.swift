import Darwin
import Foundation
import Testing
@testable import MonitorCore

@Suite struct ProcessTests {
    private typealias Entry = ProcessSample.Entry

    private func entry(_ pid: Int32, parent: Int32 = 1, responsible: Int32? = nil, started: UInt64 = 1, cpu: Double? = 0, isHidden: Bool = false,
                       memory: UInt64 = 0, uid: UInt32 = 501, user: String = "me", path: String = "/bin/tool") -> Entry {
        Entry(pid: pid, started: started, parent: parent, responsible: responsible ?? pid, uid: uid, user: user, path: path, name: "p\(pid)",
              counters: cpu.map { .init(cpuSeconds: $0, memory: memory, detail: isHidden ? nil : .init(joules: $0, read: UInt64($0 * 100), written: 0, threads: 3)) })
    }

    private func rows(_ old: [Entry]?, _ new: [Entry], shown: [ProcessRow] = [], seconds: Double = 2) -> [ProcessRow] {
        ProcessSample.rows(from: old.map { ProcessSample(entries: $0) }, shown: shown, to: ProcessSample(entries: new), seconds: seconds)
    }

    private func tree(_ entries: [Entry], isTree: Bool = true, search: String = "", sort: ProcessSort = ProcessSort()) -> ProcessTree {
        ProcessTree(rows(entries.map { var old = $0; old.counters?.cpuSeconds = 0; return old }, entries), isTree: isTree, search: search, sort: sort)
    }

    @Test func measuresBetweenTwoReadings() {
        let row = rows([entry(10, cpu: 5)], [entry(10, cpu: 6)])[0]
        #expect(row.cpu == .value(0.5))
        #expect(row.read == .value(50))
        #expect(row.threads == .value(3))
        #expect(row.change == nil)
    }

    @Test func neverInventsAReading() {
        #expect(rows(nil, [entry(10, cpu: 5)])[0].cpu.value == nil, "nothing to compare with")
        #expect(rows(nil, [entry(10, cpu: 5)])[0].change == nil, "not new, only not seen before")
        #expect(rows([entry(10, cpu: 5)], [entry(10, cpu: 6)], seconds: 60)[0].cpu.value == nil, "after a sleep")
        #expect(rows([entry(10, cpu: nil)], [entry(10, cpu: 900)])[0].cpu.value == nil, "ps failed the last time")
        #expect(rows([entry(10)], [entry(10, cpu: nil)])[0].memory.value == nil)
        let hidden = rows([entry(10, cpu: 5, isHidden: true)], [entry(10, cpu: 6, isHidden: true, memory: 7)])[0]
        #expect(hidden.cpu == .value(0.5) && hidden.memory == .value(7) && hidden.isMemoryApproximate)
        #expect(hidden.read.value == nil && hidden.watts.value == nil && hidden.threads.value == nil)
    }

    @Test func marksNewAndEndedOnce() {
        let first = rows(nil, [entry(10), entry(11)])
        let second = rows([entry(10), entry(11)], [entry(10), entry(12, cpu: 1)], shown: first)
        #expect(second.map(\.pid) == [10, 12, 11])
        #expect(second.map(\.change) == [nil, .new, .ended])
        #expect(second[1].cpu == .value(0.5), "a new one counts in full")
        #expect(rows([entry(10), entry(12)], [entry(10), entry(12)], shown: second).map(\.change) == [nil, nil])
        #expect(rows([entry(10)], [entry(10, started: 2)], shown: first)[0].change == .new, "the number was reused")
    }

    @Test func nestsUnderTheParentOrTheApp() {
        let tree = tree([entry(20), entry(21, parent: 20), entry(22, responsible: 20), entry(23, parent: 99), entry(24, responsible: 99)])
        #expect(Set(tree.top) == [20, 23, 24])
        #expect(Set(tree.children[20] ?? []) == [21, 22])
        #expect(tree.countBelow(20) == 2)
    }

    @Test func survivesTwoThatPointAtEachOther() {
        let tree = tree([entry(20, responsible: 21), entry(21, parent: 20)])
        #expect(tree.top.count == 1)
        #expect(tree.children.values.flatMap { $0 }.count == 1)
    }

    @Test func putsTheBusiestGroupFirst() {
        let entries = [entry(20, cpu: 0.1), entry(21, parent: 20, cpu: 4), entry(30, cpu: 2), entry(40, cpu: nil)]
        #expect(tree(entries).top == [20, 30, 40])
        #expect(tree(entries, isTree: false).top == [21, 30, 20, 40])
        #expect(tree(entries, isTree: false, sort: ProcessSort(.cpu, isAscending: true)).top == [20, 30, 21, 40], "missing stays last")
        #expect(tree(entries, isTree: false, sort: ProcessSort(.name, isAscending: true)).top == [20, 21, 30, 40])
    }

    @Test func searchKeepsWhatAMatchIsUnder() {
        let entries = [entry(20), entry(21, parent: 20, user: "_web"), entry(30)]
        let found = tree(entries, search: " P21 ")
        #expect(found.top == [20] && found.children[20] == [21])
        #expect(found.matches == 1)
        #expect(tree(entries, isTree: false, search: "_web").top == [21])
        #expect(tree(entries, isTree: false, search: "3").top == [30])
        #expect(tree(entries, search: "nothing").matches == 0)
    }

    @Test func readsPs() {
        let counters = ProcessReader.parse("  607 310272  14:25.67\n    1  100 101:00,50\nnot a line\n 5 x 0:00.00\n")
        #expect(counters.count == 2)
        #expect(counters[607]?.memory == 310_272 * 1024)
        #expect(abs((counters[607]?.cpuSeconds ?? 0) - 865.67) < 0.001)
        #expect(counters[1]?.cpuSeconds == 6060.5)
    }

    @Test func leavesAloneWhatTheMacNeeds() {
        func block(_ entry: Entry, ownPid: Int32 = 1) -> ProcessControl.Block? { ProcessControl.quitBlock(rows(nil, [entry])[0], ownPid: ownPid, ownUser: 501) }
        #expect(block(entry(10)) == nil)
        #expect(block(entry(10), ownPid: 10) != nil)
        #expect(block(entry(10, uid: 0))?.title.contains("macOS") == true)
        #expect(block(entry(10, uid: 502))?.title.contains("another user") == true)
        #expect(block(entry(10, path: "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow")) != nil)
        let own = getuid()
        #expect(ProcessControl.pauseBlock(rows(nil, [entry(10, uid: own, path: "/usr/sbin/cfprefsd")])[0]) != nil)
        #expect(ProcessControl.pauseBlock(rows(nil, [entry(10, uid: own, path: "/Applications/A.app/Contents/MacOS/A")])[0]) == nil)
    }

    @Test func findsTheAppOfAHelper() {
        #expect(rows(nil, [entry(1, path: "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B")])[0].appPath == "/Applications/A.app")
        #expect(rows(nil, [entry(1, path: "/bin/zsh")])[0].appPath == nil)
    }

    @Test func formatsSmallAmounts() {
        #expect(Format.processMemory(0) == "0 MB")
        #expect(Format.processMemory(1000) == "<1 MB")
        #expect(Format.processMemory(640 << 20) == "640 MB")
        #expect(Format.processMemory(3 << 30).hasSuffix(" GB"))
        #expect(Format.processPercent(0.0001).hasPrefix("<"))
        #expect(Format.processPercent(0) == "\(Format.decimal(0, places: 1))%")
    }

    // MARK: On the real Mac, with processes started here

    private func start(_ script: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        return process
    }

    private func row(_ process: Process) async throws -> ProcessRow {
        try #require(await ProcessReader().read().value?.first { $0.pid == process.processIdentifier })
    }

    @Test func pausesResumesAndQuits() async throws {
        let process = try start("while :; do sleep 0.1; done")
        defer { kill(process.processIdentifier, SIGKILL) }
        let row = try await row(process)
        #expect(row.uid == getuid() && !row.isPaused)
        #expect(await ProcessControl.pause(row) == .done)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await self.row(process).isPaused)
        #expect(await ProcessControl.resume(row) == .done)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await !self.row(process).isPaused)
        #expect(await ProcessControl.pause(row) == .done)
        #expect(await ProcessControl.quit(row) == .done, "also when paused")
        #expect(await ProcessControl.quit(row) == .alreadyEnded)
        #expect(await ProcessControl.pause(row) == .alreadyEnded)
    }

    @Test func oneThatEndedButIsStillListedIsNotRunning() async throws {
        var pid: pid_t = 0, arguments = [strdup("sleep"), strdup("30"), nil]
        defer { arguments.forEach { free($0) } }
        try #require(posix_spawn(&pid, "/bin/sleep", nil, nil, &arguments, nil) == 0)
        // As another user's: only the short information is there.
        let row = rows(nil, [entry(pid, uid: 0)])[0]
        #expect(ProcessControl.isRunning(row))
        kill(pid, SIGKILL)
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(pid, 0) == 0, "nobody took note of its end yet")
        #expect(!ProcessControl.isRunning(row))
        waitpid(pid, nil, 0)
        #expect(!ProcessControl.isRunning(row))
    }

    @Test func saysWhenAProcessWontQuit() async throws {
        let process = try start("trap '' TERM; while :; do sleep 0.1; done")
        defer { kill(process.processIdentifier, SIGKILL) }
        try await Task.sleep(for: .milliseconds(300))
        let row = try await row(process)
        #expect(await ProcessControl.quit(row) == .stillRunning)
        #expect(await ProcessControl.forceQuit(row) == .done)
    }

    @Test func readsTheRealMac() async throws {
        let reader = ProcessReader()
        _ = await reader.read()
        try await Task.sleep(for: .milliseconds(600))
        let rows = try #require(await reader.read().value)
        let own = try #require(rows.first { $0.pid == getpid() }), launchd = try #require(rows.first { $0.pid == 1 })
        #expect(own.cpu.value != nil && own.threads.value ?? 0 > 0 && !own.isMemoryApproximate)
        #expect(launchd.user == "root" && launchd.cpu.value != nil && launchd.isMemoryApproximate && launchd.threads.value == nil)
        let tree = ProcessTree(rows, isTree: true)
        #expect(tree.top.count + tree.children.values.reduce(0) { $0 + $1.count } == tree.rows.count, "nobody is lost")
    }
}
