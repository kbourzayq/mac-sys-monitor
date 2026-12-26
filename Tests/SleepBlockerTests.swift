import Foundation
import IOKit.pwr_mgt
import Testing
@testable import MonitorCore

@Suite struct SleepBlockerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func block(_ type: String = "PreventUserIdleSystemSleep", by name: String = "Editor", for client: Int? = nil, since seconds: Double? = 60,
                       level: Int = 255, uses: [String]? = nil) -> [String: Any] {
        var block: [String: Any] = ["AssertType": type, "AssertionTrueType": type, "Process Name": name, "AssertLevel": level]
        block["AssertionOnBehalfOfPID"] = client
        block["ResourcesUsed"] = uses
        block["AssertStartWhen"] = seconds.map { now.addingTimeInterval(-$0) }
        return block
    }

    /// Processes from 900 up are macOS's, and 11 is a helper of 10.
    private func list(_ processes: [Int32: [[String: Any]]]) -> [SleepBlocker] {
        SleepBlocker.list(processes, now: now) { pid, name in (pid == 11 ? 10 : pid, name ?? "App \(pid)", pid >= 900) }
    }

    @Test func joinsTheBlocksOfOneApp() {
        #expect(list([10: [block(since: 60), block("PreventUserIdleDisplaySleep", since: 30)], 11: [block(since: 600)]]).map(\.seconds) == [600])
        #expect(list([10: [block(), block("PreventUserIdleDisplaySleep")]]).first?.keepsScreenOn == true)
        #expect(list([10: [block()]]).first?.keepsScreenOn == false)
    }

    @Test func creditsTheAppASystemServiceWorksFor() {
        let sound = list([950: [block(by: "coreaudiod", for: 20, uses: ["audio-out", "Speakers"])]])
        #expect(sound == [SleepBlocker(pid: 20, name: "App 20", keepsScreenOn: false, playsSound: true, seconds: 60)])
        #expect(list([951: [block(by: "runningboardd", for: 20)]]).first?.playsSound == false)
        #expect(list([950: [block(by: "coreaudiod", for: 20, uses: ["audio-in", "Microphone"])]]).first?.playsSound == false, "recording")
    }

    @Test func leavesOutWhatIsNotABlock() {
        #expect(list([901: [block(by: "powerd")]]).isEmpty, "the screen is on")
        #expect(list([902: [block("UserIsActive")], 901: [block("InternalPreventDisplaySleep", by: "powerd")]]).isEmpty)
        #expect(list([10: [block(level: 0)]]).isEmpty, "switched off")
        #expect(list([:]).isEmpty)
    }

    @Test func putsMacOSInOneRowAndTheLongestFirst() {
        let rows = list([910: [block(since: 5)], 911: [block(since: 90)], 10: [block(since: 600)], 20: [block(since: nil)]])
        #expect(rows.map(\.pid) == [10, 0, 20])
        #expect(rows.map(\.seconds) == [600, 90, nil], "an unknown time stays unknown")
        #expect(rows[1].name == "macOS")
    }

    @Test func readsAnOldTypeName() {
        var old = block("NoIdleSleepAssertion")
        old["AssertionTrueType"] = "PreventUserIdleSystemSleep"
        #expect(list([10: [old]]).count == 1)
    }

    @Test func findsARealBlock() async throws {
        var id = IOPMAssertionID(0)
        try #require(IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Mac Sys Monitor test" as CFString, &id) == kIOReturnSuccess)
        defer { IOPMAssertionRelease(id) }
        let owner = AppOwner.find(getpid())
        let blockers = try #require(await SleepBlockerReader.read().value)
        #expect(blockers.contains { $0.pid == owner.pid || $0.pid == 0 })
    }
}
