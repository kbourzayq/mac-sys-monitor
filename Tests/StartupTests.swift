import Foundation
import Testing
@testable import MonitorCore

@Suite struct StartupTests {
    private func job(_ plist: [String: Any], isDaemon: Bool = false, isApple: Bool = false, app: String? = nil) -> StartupReader.Job? {
        StartupReader.job(plist, file: "/x.plist", isDaemon: isDaemon, isApple: isApple, me: "me", app: app)
    }

    @Test func saysWhenItStarts() {
        func starts(_ plist: [String: Any], _ isDaemon: Bool = false) -> String { StartupReader.starts(plist, isDaemon: isDaemon) }
        #expect(starts([:]) == "When needed")
        #expect(starts(["RunAtLoad": true]) == "When you log in")
        #expect(starts(["RunAtLoad": false, "MachServices": [:]]) == "When needed")
        #expect(starts(["KeepAlive": true], true) == "When the Mac starts, kept on")
        #expect(starts(["KeepAlive": ["Crashed": true]], true) == "When needed")
        #expect(starts(["StartInterval": 3_600]) == "Every hour")
        #expect(starts(["StartInterval": 300]) == "Every 5 min")
        #expect(starts(["StartInterval": 90]) == "Every 90 s")
        #expect(starts(["RunAtLoad": true, "WatchPaths": ["/a"]]) == "When you log in, when a file changes")
        #expect(starts(["StartCalendarInterval": ["Hour": 3]]) == "At set times")
    }

    @Test func namesIt() throws {
        let tool = try #require(job(["Label": "com.example.a", "ProgramArguments": ["/opt/tools/backup", "-v"]]))
        #expect(tool.name == "backup" && tool.program == "/opt/tools/backup" && tool.user == "me" && tool.tool == nil)
        let script = try #require(job(["Label": "com.example.b", "ProgramArguments": ["/bin/sh", "/x.sh"]]))
        #expect(script.name == "com.example.b" && script.tool == "sh", "the shell's name and signature say nothing about it")
        #expect(job(["Label": "l", "Program": "/Applications/Big App.app/Contents/MacOS/big"])?.name == "Big App")
        #expect(job(["Label": "l", "BundleProgram": "Contents/Resources/agent"], app: "/A.app")?.program == "/A.app/Contents/Resources/agent")
        #expect(job(["Label": "l", "Program": "/a/b"], isDaemon: true)?.user == "root")
        #expect(job(["Label": "l", "Program": "/a/b", "UserName": "_x"], isDaemon: true)?.user == "_x")
        #expect(job(["Program": "/a/b"]) == nil)
    }

    @Test func readsLaunchd() {
        let services = StartupReader.parse("""
        gui/501 = {
        \tenvironment = {
        \t\tA => 1
        \t}

        \tservices = {
        \t\t    1052      - \tcom.example.sync
        \t\t       0      0 \tcom.example.idle
        \t\t       0   (pe) \tcom.example.odd
        \t}

        \tunmanaged processes = {
        \t\t  7 - \tcom.example.no
        \t}
        }
        """, "disabled services = {\n\t\t\"com.example.idle\" => disabled\n\t\t\"com.example.sync\" => enabled\n\t}")
        #expect(services == .init(pids: ["com.example.sync": 1052, "com.example.idle": 0, "com.example.odd": 0], isOn: ["com.example.idle": false, "com.example.sync": true]))
        #expect(StartupReader.parse("", "") == .init())
    }

    @Test func onlyAMissingFileIsMissing() {
        #expect(StartupReader.isMissing("/no/such/program"))
        #expect(!StartupReader.isMissing("/bin/ls"))
        #expect(!StartupReader.isMissing("sh"), "found by launchd in its own folders")
        #expect(!StartupReader.isMissing("/private/var/root/x"), "a closed folder proves nothing")
    }

    @Test func checksAFileThatIsNotRunning() throws {
        #expect(ProcessDetailsReader.signer(file: "/bin/ls") == .value(.apple))
        #expect(ProcessDetailsReader.signer(file: "/etc/master.passwd").reason == "Only administrators can read it")
        let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "#!/bin/sh\n".write(to: script, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: script) }
        #expect(ProcessDetailsReader.signer(file: script.path) == .value(.nobody))
    }

    @Test func readsThisMac() async {
        let reader = StartupReader(), list = await reader.read()
        let apple = list.items.filter(\.isApple)
        #expect(apple.count > 300 && apple.contains { if case .running = $0.now { true } else { false } })
        #expect(apple.allSatisfy { $0.signer.value != .mismatch })
        #expect(list.problems.isEmpty, "\(list.problems)")
        #expect(Set(list.items.map(\.id)).count == list.items.count)
        let start = ContinuousClock.now
        _ = await reader.read()
        #expect(ContinuousClock.now - start < .seconds(2), "the second reading reuses the first")
    }
}
