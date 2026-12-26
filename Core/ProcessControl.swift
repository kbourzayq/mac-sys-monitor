import Darwin

/// The only code that quits, pauses or resumes from the Processes window. Only after the user confirmed.
public enum ProcessControl {
    public enum Outcome: Sendable { case done, alreadyEnded, stillRunning, refused, noAnswer }

    /// Why it must be left alone. Nil if it may be stopped.
    public struct Block: Sendable, Equatable {
        public let title, reason: String
        /// Admin mode lifts it.
        public var needsAdmin = false
    }

    public static func quitBlock(_ row: ProcessRow) -> Block? { quitBlock(row, ownPid: getpid(), ownUser: getuid(), isAdmin: Admin.isOn) }

    static func quitBlock(_ row: ProcessRow, ownPid: Int32, ownUser: UInt32, isAdmin: Bool = false) -> Block? {
        if row.pid == ownPid { return Block(title: "This is Mac Sys Monitor itself", reason: "You can quit it from its own menu.") }
        if let danger = danger(row.pid, row.path) { return Block(title: "macOS needs “\(row.name)”", reason: "\(danger) This stays blocked in admin mode.") }
        if row.uid != ownUser {
            // People's accounts start at 500.
            guard isAdmin else { return Block(title: "“\(row.name)” belongs to \(row.uid < 500 ? "macOS" : "another user")", reason: "You need admin rights to quit or pause it.", needsAdmin: true) }
            // Without it, nobody could tell this process from a later one with the same number.
            if row.adminStart == nil { return Block(title: "Admin mode has only just started", reason: "Try again in a few seconds.") }
        }
        return nil
    }

    /// What happens to the Mac if it stops. The admin helper checks this too.
    static func danger(_ pid: Int32, _ path: String) -> String? {
        if pid <= 1 { return "Stopping it could crash the Mac." }
        guard isPartOfMacOS(path), let name = path.split(separator: "/").last else { return nil }
        if crashing.contains(String(name)) { return "Stopping it could crash the Mac." }
        return ["loginwindow", "WindowServer"].contains(name) ? "Stopping it would log you out." : nil
    }

    /// Those with `_PanicOnCrash` in their file in /System/Library/LaunchDaemons, on macOS 27.
    private static let crashing: Set = ["kernelmanager_helper", "kernelmanagerd", "logd", "usermanagerd", "opendirectoryd", "remoted", "watchdogd"]

    /// Also when macOS doesn't say where it is.
    public static func isPartOfMacOS(_ path: String) -> Bool {
        path.isEmpty || !path.hasPrefix("/usr/local/") && ["/System/", "/Library/Apple/", "/usr/", "/bin/", "/sbin/"].contains { path.hasPrefix($0) }
    }

    /// Many apps wait for these services, this one included, so pausing one could leave no way to resume it.
    public static func pauseBlock(_ row: ProcessRow) -> Block? {
        if let block = quitBlock(row) { return block }
        // The user's own tools, such as a shell, can be paused.
        guard row.uid == getuid() ? row.path.isEmpty || ["/System/Library/", "/usr/libexec/", "/usr/sbin/"].contains(where: { row.path.hasPrefix($0) }) : isPartOfMacOS(row.path) else { return nil }
        return Block(title: "macOS needs “\(row.name)”", reason: "Pausing it could freeze the Mac." + (row.uid == getuid() ? "" : " This stays blocked in admin mode."))
    }

    /// Waits up to 3 seconds. `ask`: how to ask an app, so it can offer to save. Without it, a signal.
    public static func quit(_ row: ProcessRow, ask: (@MainActor @Sendable () -> Bool)? = nil) async -> Outcome {
        guard quitBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        if row.uid != getuid() { return await stop(row, .quit) }
        // A paused process can't answer.
        if isPaused(row) { kill(row.pid, SIGCONT) }
        if let ask {
            guard await ask() else { return isRunning(row) ? .stillRunning : .done }
        } else {
            kill(row.pid, SIGTERM)
        }
        return await waitForEnd(row)
    }

    /// Ends it at once: unsaved work is lost.
    public static func forceQuit(_ row: ProcessRow) async -> Outcome {
        guard quitBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        if row.uid != getuid() { return await stop(row, .forceQuit) }
        kill(row.pid, SIGKILL)
        return await waitForEnd(row)
    }

    public static func pause(_ row: ProcessRow) async -> Outcome {
        guard pauseBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        if row.uid != getuid() { return await stop(row, .pause) }
        return kill(row.pid, SIGSTOP) == 0 ? .done : .refused
    }

    public static func resume(_ row: ProcessRow) async -> Outcome {
        guard quitBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        if row.uid != getuid() { return await stop(row, .resume) }
        return kill(row.pid, SIGCONT) == 0 ? .done : .refused
    }

    /// Of a process that isn't the user's.
    private static func stop(_ row: ProcessRow, _ how: AdminTask.Stop) async -> Outcome {
        guard let started = row.adminStart else { return .refused }
        let answer: AdminTask.StopAnswer? = await Admin.ask(.stop(pid: row.pid, started: started, how: how))
        switch answer {
        case .ended: return .alreadyEnded
        case .refused: return .refused
        case nil: return .noAnswer
        case .done: return [.quit, .forceQuit].contains(how) ? await waitForEnd(row) : .done
        }
    }

    /// Compares the start time too: macOS may have given the number to another process.
    static func isRunning(_ row: ProcessRow) -> Bool {
        // Hidden ones only tell that they exist. The helper compares their start time.
        // One that ended can stay in the list until what started it takes note.
        guard row.uid == getuid() else { return ProcessReader.info(row.pid).map { $0.pbsi_status != UInt32(SZOMB) } ?? false }
        return ProcessReader.usage(row.pid).map { $0.ri_proc_start_abstime == row.id.started } ?? false
    }

    static func isPaused(_ row: ProcessRow) -> Bool { ProcessReader.info(row.pid)?.pbsi_status == UInt32(SSTOP) }

    private static func waitForEnd(_ row: ProcessRow) async -> Outcome {
        for _ in 0..<30 {
            if !isRunning(row) { return .done }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return isRunning(row) ? .stillRunning : .done
    }
}
