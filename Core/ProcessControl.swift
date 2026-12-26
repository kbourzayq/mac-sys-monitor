import Darwin

/// The only code that quits, pauses or resumes from the Processes window. Only after the user confirmed.
public enum ProcessControl {
    public enum Outcome: Sendable { case done, alreadyEnded, stillRunning, refused }

    /// Why it must be left alone. Nil if it may be stopped.
    public struct Block: Sendable, Equatable {
        public let title, reason: String
    }

    public static func quitBlock(_ row: ProcessRow) -> Block? { quitBlock(row, ownPid: getpid(), ownUser: getuid()) }

    static func quitBlock(_ row: ProcessRow, ownPid: Int32, ownUser: UInt32) -> Block? {
        if row.pid == ownPid { return Block(title: "This is Mac Sys Monitor itself", reason: "You can quit it from its own menu.") }
        if row.uid != ownUser {
            // People's accounts start at 500.
            return Block(title: "“\(row.name)” belongs to \(row.uid < 500 ? "macOS" : "another user")", reason: "You need admin rights to quit or pause it.")
        }
        if row.path == "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow" {
            return Block(title: "macOS needs “\(row.name)”", reason: "Stopping it would log you out.")
        }
        return nil
    }

    /// Many apps wait for these services, this one included, so pausing one could leave no way to resume it.
    public static func pauseBlock(_ row: ProcessRow) -> Block? {
        if let block = quitBlock(row) { return block }
        guard row.path.isEmpty || ["/System/Library/", "/usr/libexec/", "/usr/sbin/"].contains(where: { row.path.hasPrefix($0) }) else { return nil }
        return Block(title: "macOS needs “\(row.name)”", reason: "Pausing it could freeze the Mac.")
    }

    /// Waits up to 3 seconds. `ask`: how to ask an app, so it can offer to save. Without it, a signal.
    public static func quit(_ row: ProcessRow, ask: (@MainActor @Sendable () -> Bool)? = nil) async -> Outcome {
        guard quitBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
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
        kill(row.pid, SIGKILL)
        return await waitForEnd(row)
    }

    public static func pause(_ row: ProcessRow) -> Outcome {
        guard pauseBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        return kill(row.pid, SIGSTOP) == 0 ? .done : .refused
    }

    public static func resume(_ row: ProcessRow) -> Outcome {
        guard quitBlock(row) == nil else { return .refused }
        guard isRunning(row) else { return .alreadyEnded }
        return kill(row.pid, SIGCONT) == 0 ? .done : .refused
    }

    /// Compares the start time too: macOS may have given the number to another process.
    static func isRunning(_ row: ProcessRow) -> Bool {
        ProcessReader.usage(row.pid).map { $0.ri_proc_start_abstime == row.id.started } ?? false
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
