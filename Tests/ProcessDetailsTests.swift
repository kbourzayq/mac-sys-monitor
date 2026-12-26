import Darwin
import Foundation
import Testing
@testable import MonitorCore

@Suite struct ProcessDetailsTests {
    private func row(_ pid: Int32, started: UInt64 = 1, parent: Int32 = 1, responsible: Int32? = nil, path: String = "/bin/tool", cpu: Double = 0) -> ProcessRow {
        ProcessSample.rows(from: nil, shown: [], to: ProcessSample(entries: [2, 3, 4].map { .init(pid: $0, responsible: $0, path: "", name: "") } + [
            .init(pid: pid, started: started, parent: parent, responsible: responsible ?? pid, path: path, name: "p", counters: .init(cpuSeconds: cpu, memory: 7)),
        ]), seconds: 2).last!
    }

    // MARK: Command

    private func block(_ count: UInt8, _ parts: [String]) -> ArraySlice<UInt8> {
        ([count, 0, 0, 0] + Array("/bin/node".utf8) + [0, 0, 0] + parts.flatMap { Array($0.utf8) + [0] })[...]
    }

    @Test func readsArgumentsButNeverTheEnvironment() {
        #expect(ProcessDetailsReader.parse(block(3, ["node", "", "a b", "SECRET=1", "PATH=/"])) == "node  a b")
        #expect(ProcessDetailsReader.parse(block(1, ["node", "SECRET=1"])) == "node")
        #expect(ProcessDetailsReader.parse(block(0, ["SECRET=1"])) == nil)
        #expect(ProcessDetailsReader.parse([1, 0, 0, 0][...]) == nil)
        #expect(ProcessDetailsReader.parse([][...]) == nil)
    }

    @Test func readsPsTimes() {
        #expect(ProcessDetailsReader.parse("03-18:13:13 /sbin/launchd\n")?.seconds == 324_793)
        #expect(ProcessDetailsReader.parse("   02:05 /usr/libexec/x  -a b\n")?.command == "/usr/libexec/x  -a b")
        #expect(ProcessDetailsReader.parse("   02:05 x")?.seconds == 125)
        #expect(ProcessDetailsReader.parse("") == nil)
        #expect(ProcessDetailsReader.parse("no time") == nil)
    }

    // MARK: Files, connections, names

    @Test func listsAFileOnce() {
        let files = OpenFiles([.init(path: "/b", isRead: true, isWritten: false), nil, .init(path: "/b", isRead: false, isWritten: true), .init(path: "/a", isRead: true, isWritten: false)])
        #expect(files.files == [.init(path: "/a", isRead: true, isWritten: false), .init(path: "/b", isRead: true, isWritten: true)])
        #expect(files.withoutPath == 1)
    }

    @Test func writesAddresses() {
        #expect(Connection.text([127, 0, 0, 1], port: 3000) == "127.0.0.1:3000")
        #expect(Connection.text([0, 0, 0, 0], port: 3000) == "Any:3000")
        #expect(Connection.text([UInt8](repeating: 0, count: 16), port: 0) == "Any")
        #expect(Connection.text([UInt8](repeating: 0, count: 15) + [1], port: 80) == "[::1]:80")
    }

    @Test func shortensCertificateNames() {
        #expect(Signer.name("Developer ID Application: Example Inc. (AB12CD34EF)") == "Example Inc.")
        #expect(Signer.name("My own certificate") == "My own certificate")
        #expect(Signer.name("Developer ID Application: Example (Europe)") == "Example (Europe)")
    }

    @Test func servicesBorrowTheIconOfTheirApp() {
        let app = row(20, path: "/Applications/A.app/Contents/MacOS/A"), rows = [Int32(20): app]
        func child(_ path: String) -> ProcessRow {
            ProcessSample.rows(from: nil, shown: [], to: ProcessSample(entries: [
                .init(pid: 20, responsible: 20, path: "", name: ""), .init(pid: 21, responsible: 20, path: path, name: "")]), seconds: 2)[1]
        }
        #expect(child("/System/X.framework/XPCServices/Web.xpc/Contents/MacOS/Web").appPaths(in: rows) == ["/Applications/A.app"])
        #expect(child("/opt/homebrew/bin/node").appPaths(in: rows).isEmpty)
        #expect(app.appPaths(in: rows) == ["/Applications/A.app"])
    }

    @Test func remembersAMinute() {
        let start = ContinuousClock.now, first = row(10)
        var history = HistoryPoint.add([first], to: [:], at: start)
        history = HistoryPoint.add([first], to: history, at: start + .seconds(2))
        #expect(history[first.id]?.map(\.memory) == [7, 7])
        #expect(HistoryPoint.add([first], to: history, at: start + .seconds(61))[first.id]?.count == 2, "the first one is too old")
        #expect(HistoryPoint.add([], to: history, at: start + .seconds(4)).isEmpty)
        var ended = first
        ended.change = .ended
        #expect(HistoryPoint.add([ended], to: history, at: start + .seconds(4))[first.id]?.count == 2)
    }

    // MARK: On the real Mac, with programs started here

    private func start(_ path: String, _ arguments: [String], in folder: URL) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        try process.run()
        return process
    }

    private func row(_ process: Process) async throws -> ProcessRow {
        try #require(await ProcessReader().read().value?.first { $0.pid == process.processIdentifier })
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test @MainActor func followsAProcessUntilItEnds() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = try start("/bin/sh", ["-c", "exec 3>open.txt; while :; do sleep 0.2; done"], in: folder)
        defer { kill(process.processIdentifier, SIGKILL) }
        try await Task.sleep(for: .milliseconds(300))
        let row = try await row(process), watch = ProcessWatch(row)
        let parent = try #require(await ProcessReader().read().value?.first { $0.pid == getpid() })
        await watch.update([parent, row])
        let details = try #require(watch.details)
        #expect(details.command.value?.contains("exec 3>open.txt") == true)
        #expect(details.folder.value?.hasSuffix(folder.lastPathComponent) == true)
        #expect(abs(details.started.value?.timeIntervalSinceNow ?? 99) < 5)
        let file = details.files.value?.files.first { $0.path.hasSuffix("open.txt") }
        #expect(file?.isWritten == true && file?.isRead == false)
        #expect(details.connections == .value([]))
        #expect(watch.signer == .value(.apple))
        await watch.update([])
        #expect(watch.launcher?.pid == getpid())
        #expect(watch.endedAt != nil && watch.details == details, "keeps what was last known")
    }

    @Test func describesASystemProcess() async throws {
        let launchd = try #require(await ProcessReader().read().value?.first { $0.pid == 1 })
        let details = await ProcessDetailsReader.read(launchd)
        #expect(details.command.value?.contains("launchd") == true)
        #expect(details.started.value.map { $0 < .now } == true)
        #expect(details.folder.value == nil && details.files.value == nil && details.connections.value == nil)
        #expect(await ProcessDetailsReader.signer(1) == .value(.apple))
    }

    @Test func seesAConnection() async throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in()
        (address.sin_family, address.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        try #require(bound == 0 && listen(listener, 1) == 0)
        let own = try #require(await ProcessReader().read().value?.first { $0.pid == getpid() })
        let found = await ProcessDetailsReader.read(own).connections.value ?? []
        #expect(found.contains { $0.isTCP && $0.local.hasPrefix("127.0.0.1:") && $0.remote == "Any" && $0.state == "Waiting" })
    }

    @Test func noticesAChangedOrReplacedProgram() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(_ name: String) async throws -> (Process, URL) {
            let copy = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: copy)
            let signing = try start("/usr/bin/codesign", ["-f", "-s", "-", copy.path], in: folder)
            signing.waitUntilExit()
            let process = try start(copy.path, ["30"], in: folder)
            try await Task.sleep(for: .milliseconds(300))
            return (process, copy)
        }
        let (changed, file) = try await run("changed"), (replaced, other) = try await run("replaced")
        defer { [changed, replaced].forEach { kill($0.processIdentifier, SIGKILL) } }
        #expect(await ProcessDetailsReader.signer(changed.processIdentifier) == .value(.nobody))
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: handle.seekToEndOfFile() / 3)
        try handle.write(contentsOf: Data([1, 2, 3, 4]))
        try handle.close()
        #expect(await ProcessDetailsReader.signer(changed.processIdentifier) == .value(.mismatch))
        try FileManager.default.removeItem(at: other)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/cat"), to: other)
        #expect(await ProcessDetailsReader.signer(replaced.processIdentifier).reason != nil, "an update is no alarm")
    }
}
