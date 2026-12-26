import Foundation
import IOKit.pwr_mgt

/// An app that is stopping the Mac from sleeping by itself.
public struct SleepBlocker: Sendable, Equatable {
    /// 0 for macOS itself, whose many small services count as one.
    public let pid: Int32
    public let name: String
    public let keepsScreenOn: Bool
    public let playsSound: Bool
    /// Seconds since its oldest block began. Nil if macOS doesn't say.
    public let seconds: Double?

    typealias Owner = (pid: Int32, name: String, isMacOS: Bool)

    private static let macTypes: Set = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NetworkClientActive"]
    private static let screenType = "PreventUserIdleDisplaySleep"

    /// One row per app, the longest first.
    static func list(_ processes: [Int32: [[String: Any]]], now: Date, owner: (Int32, String?) -> Owner) -> [SleepBlocker] {
        var found: [Int32: SleepBlocker] = [:]
        for (holder, blocks) in processes {
            for block in blocks {
                let holderName = block["Process Name"] as? String
                // An old type name, such as "NoIdleSleepAssertion", has its current one in the second key.
                guard let type = block["AssertionTrueType"] as? String ?? block["AssertType"] as? String,
                      type == screenType || macTypes.contains(type), (block["AssertLevel"] as? NSNumber)?.intValue != 0 else { continue }
                // Services such as the sound system hold blocks for apps.
                let client = (block["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value
                // powerd's own block only says that the screen is on.
                if client == nil, holderName == "powerd" { continue }
                let app = owner(client ?? holder, client == nil ? holderName : nil)
                let pid = app.isMacOS ? 0 : app.pid, old = found[pid]
                let seconds = (block["AssertStartWhen"] as? Date).map { max(0, now.timeIntervalSince($0)) }
                found[pid] = SleepBlocker(pid: pid, name: app.isMacOS ? "macOS" : app.name,
                                          keepsScreenOn: type == screenType || old?.keepsScreenOn == true,
                                          playsSound: (block["ResourcesUsed"] as? [String])?.contains("audio-out") == true || old?.playsSound == true,
                                          seconds: [seconds, old?.seconds].compactMap { $0 }.max())
            }
        }
        return found.values.sorted { ($0.seconds ?? -1, $1.name) > ($1.seconds ?? -1, $0.name) }
    }
}

public enum SleepBlockerReader {
    /// Asynchronous, so the wait for macOS never holds up the main thread.
    static func read() async -> Reading<[SleepBlocker]> {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let processes = result?.takeRetainedValue() as? [Int32: [[String: Any]]] else {
            return .unavailable("macOS did not say what keeps the Mac awake")
        }
        return .value(SleepBlocker.list(processes, now: .now) { pid, name in
            let app = AppOwner.find(pid, fallbackName: name), path = AppOwner.path(app.pid) ?? ""
            return (app.pid, app.name, ["/System/Library/", "/usr/libexec/", "/usr/sbin/"].contains { path.hasPrefix($0) })
        })
    }
}
