import Darwin
import Foundation
import Testing
@testable import MonitorCore

@Suite struct AdminTests {
    /// Both ends in this process, without admin rights.
    private func connect(greeting: Int32 = 7, onEnd: @escaping @Sendable () -> Void = {}, _ answer: @escaping @Sendable (AdminTask, Int) -> Data?) -> (AdminLink, AsyncStream<Void>) {
        var ends: [Int32] = [0, 0]
        socketpair(AF_UNIX, SOCK_STREAM, 0, &ends)
        let (app, helper) = (ends[0], ends[1]), (ended, tell) = AsyncStream<Void>.makeStream()
        Thread.detachNewThread {
            AdminHelper.serve(helper, helper, greeting: greeting, answer)
            close(helper)
            tell.finish()
        }
        return (AdminLink(app, onEnd: onEnd), ended)
    }

    @Test func answersEachQuestion() async {
        let (link, ended) = connect { task, id in
            guard case .details(let pid) = task else { return nil }
            // The first asked is the last answered.
            usleep(useconds_t(20_000 * (5 - pid)))
            return AdminHelper.encode(pid * 10, id: id)
        }
        #expect(await link.open(timeout: 5) == 7)
        let answers = await withTaskGroup(of: (Int32, Int32?).self) { group in
            for pid in Int32(1)...4 { group.addTask { (pid, await link.ask(.details(pid: pid), timeout: 5)) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        #expect(answers == [1: 10, 2: 20, 3: 30, 4: 40])
        let none: Int32? = await link.ask(.figures, timeout: 0.1)
        #expect(none == nil, "no answer in time")
        link.close()
        for await _ in ended {}
        let after: Int32? = await link.ask(.details(pid: 1), timeout: 5)
        #expect(after == nil, "closed, and the helper has ended")
    }

    @Test func carriesLongAnswers() async {
        let long = String(repeating: "é\n", count: 300_000)
        let (link, _) = connect { _, id in AdminHelper.encode(long, id: id) }
        _ = await link.open(timeout: 5)
        let answer: String? = await link.ask(.record(pid: 1), timeout: 10)
        #expect(answer == long)
        link.close()
    }

    @Test func tellsWhenTheHelperIsGone() async {
        var ends: [Int32] = [0, 0]
        socketpair(AF_UNIX, SOCK_STREAM, 0, &ends)
        let (gone, tell) = AsyncStream<Void>.makeStream()
        let link = AdminLink(ends[0]) { tell.finish() }
        close(ends[1])
        #expect(await link.open(timeout: 5) == nil)
        for await _ in gone {}
    }

    @Test func helperReadsRealProcesses() async throws {
        // As if another user asked, so this user's processes are the hidden ones.
        let (link, _) = connect { AdminHelper.answer($0, id: $1, user: 1) }
        _ = await link.open(timeout: 5)
        let figures: [AdminTask.Figures]? = await link.ask(.figures, timeout: 5)
        #expect(try #require(figures?.first { $0.pid == getpid() }).counters.detail?.threads ?? 0 > 0)
        let details: AdminTask.Details? = await link.ask(.details(pid: getpid()), timeout: 5)
        #expect(details?.folder != nil && details?.files?.files.isEmpty == false)
        let uses: [ProcessUse]? = await link.ask(.uses(path: try #require(AppOwner.path(getpid())), isFolder: false), timeout: 20)
        #expect(uses?.contains { $0.pid == getpid() } == true)
        link.close()
    }

    @Test func helperStopsOnlyWhatItShould() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        let pid = process.processIdentifier, started = try #require(ProcessReader.usage(pid)).ri_proc_start_abstime
        #expect(AdminHelper.stop(pid, started + 1, .forceQuit) == .ended, "another process with the same number")
        #expect(AdminHelper.stop(pid, started, .pause) == .refused, "a part of macOS")
        #expect(process.isRunning)
        #expect(AdminHelper.stop(pid, started, .quit) == .done)
        process.waitUntilExit()
        #expect(process.terminationStatus == SIGTERM)
        #expect(AdminHelper.stop(pid, started, .quit) == .ended)
        #expect(ProcessControl.danger(1, "/sbin/launchd") != nil && ProcessControl.danger(99, "/usr/libexec/logd") != nil && ProcessControl.danger(99, "/usr/sbin/cupsd") == nil)
        #expect(ProcessControl.isPartOfMacOS("/usr/sbin/cupsd") && ProcessControl.isPartOfMacOS("") && ProcessControl.isPartOfMacOS("/Library/Apple/System/Library/CoreServices/XProtect.app/Contents/MacOS/XProtect") && !ProcessControl.isPartOfMacOS("/usr/local/bin/x") && !ProcessControl.isPartOfMacOS("/Library/A/b"))
    }

    /// A list that is out of date would let the app crash the Mac.
    @Test func knowsWhatCrashesThisMac() throws {
        let folder = "/System/Library/LaunchDaemons"
        for file in try FileManager.default.contentsOfDirectory(atPath: folder) {
            guard let data = FileManager.default.contents(atPath: "\(folder)/\(file)"), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist.keys.contains(where: { $0.contains("PanicOn") }) || (plist["LaunchEvents"] == nil && "\(plist)".contains("_PanicOnCrash")),
                  let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first else { continue }
            #expect(ProcessControl.danger(99, program) != nil, "\(program)")
        }
    }

    @Test func runsOnlyTheRightCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A name that would do harm if the script read it as a command.
        let helper = folder.appendingPathComponent("a'; $(touch bad) \"b")
        try Data("#!/bin/sh\n/bin/echo it ran $0\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        func run(_ fingerprint: String) throws -> String {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = AdminStart.arguments(helper: helper.path, fingerprint: fingerprint, folder: folder.path)
            process.currentDirectoryURL = folder
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        let right = AdminStart.fingerprint(try Data(contentsOf: helper))
        #expect(try run(right).contains("/macsysmonitor."), "the copy ran, not the original")
        #expect(try run("0" + right.dropFirst()).isEmpty || right.hasPrefix("0"))
        #expect(try run("").isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [helper.lastPathComponent], "nothing is left behind")
    }

    @Test @MainActor func isLockedAtFirst() async {
        #expect(!Admin.isOn && Admin.shared.state == .locked)
        let answer: [AdminTask.Figures]? = await Admin.ask(.figures)
        #expect(answer == nil)
    }
}
