import CryptoKit
import Darwin
import Foundation
import os
import Security

/// Everything the helper with admin rights can do. It knows nothing else.
enum AdminTask: Codable, Sendable, Equatable {
    enum Stop: String, Codable, Sendable { case quit, forceQuit, pause, resume }
    enum StopAnswer: String, Codable, Sendable { case done, ended, refused }

    /// Of every process that isn't the user's.
    case figures
    case details(pid: Int32)
    case uses(path: String, isFolder: Bool)
    case stop(pid: Int32, started: UInt64, how: Stop)
    case record(pid: Int32)

    struct Figures: Codable, Sendable, Equatable {
        let pid: Int32
        let started: UInt64
        let counters: ProcessSample.Counters
    }

    struct Details: Codable, Sendable, Equatable {
        let folder: String?
        let files: OpenFiles?
        let connections: [Connection]?
    }
}

private struct Question: Codable { let id: Int, task: AdminTask }
private struct Answer<Value: Codable>: Codable { let id: Int, value: Value? }
private struct AnswerID: Codable { let id: Int }

/// Cuts what arrives into lines. JSON never holds a line break.
private struct Lines {
    private var rest = Data()

    mutating func add(_ new: Data) -> [Data] {
        rest.append(new)
        var lines = rest.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
        rest = lines.removeLast()
        return lines
    }
}

/// Nil at the end.
private func readSome(_ file: Int32) -> Data? {
    var bytes = [UInt8](repeating: 0, count: 65_536)
    while true {
        let count = Darwin.read(file, &bytes, bytes.count)
        if count > 0 { return Data(bytes.prefix(count)) }
        if count == 0 || errno != EINTR { return nil }
    }
}

private func writeLine(_ line: Data, to file: Int32) -> Bool {
    (line + [10]).withUnsafeBytes { bytes in
        var sent = 0
        while sent < bytes.count {
            let count = Darwin.write(file, bytes.baseAddress! + sent, bytes.count - sent)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            sent += count
        }
        return true
    }
}

// MARK: The helper

/// The other program, the only part that has admin rights. It ends when the app closes the connection or quits.
public enum AdminHelper {
    public static func main() -> Never {
        // Started by the user, with the rights of root.
        let user = getuid()
        guard geteuid() == 0, user != 0, setuid(0) == 0 else { exit(1) }
        serve(STDIN_FILENO, STDOUT_FILENO, greeting: getppid()) { answer($0, id: $1, user: user) }
        exit(0)
    }

    /// Until the other end closes. Several at once, as a recording takes seconds.
    static func serve(_ input: Int32, _ output: Int32, greeting: Int32, _ answer: @escaping @Sendable (AdminTask, Int) -> Data?) {
        let lock = OSAllocatedUnfairLock()
        let send: @Sendable (Data?) -> Void = { line in if let line { lock.withLock { _ = writeLine(line, to: output) } } }
        send(encode(greeting, id: 0))
        var lines = Lines()
        while let data = readSome(input) {
            for line in lines.add(data) {
                // Only our app writes here, so anything else means something is wrong.
                guard let question = try? JSONDecoder().decode(Question.self, from: line) else { return }
                DispatchQueue.global(qos: .userInitiated).async { send(answer(question.task, question.id)) }
            }
        }
    }

    static func encode<Value: Codable>(_ value: Value?, id: Int) -> Data? { try? JSONEncoder().encode(Answer(id: id, value: value)) }

    static func answer(_ task: AdminTask, id: Int, user: UInt32) -> Data? {
        switch task {
        case .figures: encode(figures(user), id: id)
        case .details(let pid):
            encode(AdminTask.Details(folder: PortReader.folder(pid), files: PortReader.descriptors(pid).map { ProcessDetailsReader.files(pid, $0) },
                                     connections: PortReader.descriptors(pid).map { ProcessDetailsReader.connections(pid, $0) }), id: id)
        case .uses(let path, let isFolder): encode(UseFinder.files(path, isFolder) { ProcessReader.info($0)?.pbsi_uid != user }.map { ProcessUse(id: 0, pid: $0.0, how: $0.1) }, id: id)
        case .stop(let pid, let started, let how): encode(stop(pid, started, how), id: id)
        case .record(let pid):
            // shortcut: goes on for a few seconds when the user cancels, add a way to stop it if that matters.
            encode(AppTrafficReader.run(["/usr/bin/sample", String(pid), String(ActivityRecorder.seconds), "-mayDie", "-file", "/dev/stdout"], timeout: 90).value, id: id)
        }
    }

    private static func figures(_ user: UInt32) -> [AdminTask.Figures] {
        AppOwner.allPids().compactMap { pid in
            guard let info = ProcessReader.info(pid), info.pbsi_uid != user, let (started, counters) = ProcessReader.counters(pid) else { return nil }
            return .init(pid: pid, started: started, counters: counters)
        }
    }

    /// Checks everything itself, whatever the app says.
    static func stop(_ pid: Int32, _ started: UInt64, _ how: AdminTask.Stop) -> AdminTask.StopAnswer {
        guard let usage = ProcessReader.usage(pid), usage.ri_proc_start_abstime == started else { return .ended }
        let path = AppOwner.path(pid) ?? ""
        guard ProcessControl.danger(pid, path) == nil, how != .pause || !ProcessControl.isPartOfMacOS(path) else { return .refused }
        let isPaused = ProcessReader.info(pid)?.pbsi_status == UInt32(SSTOP)
        let signal = switch how { case .quit: SIGTERM; case .forceQuit: SIGKILL; case .pause: SIGSTOP; case .resume: SIGCONT }
        guard kill(pid, signal) == 0 else { return errno == ESRCH ? .ended : .refused }
        // A paused process can't answer.
        if how == .quit, isPaused { kill(pid, SIGCONT) }
        return .done
    }
}

// MARK: The app's side

/// The connection to the helper. Closing it ends the helper.
final class AdminLink: @unchecked Sendable {
    // Everything here is only touched on this queue.
    private let queue = DispatchQueue(label: "admin-link", qos: .userInitiated)
    private let file: Int32
    private let source: any DispatchSourceRead
    private let onEnd: @Sendable () -> Void
    private var lines = Lines()
    private var waiting: [Int: (Data?) -> Void] = [:]
    /// 0 is the helper's greeting.
    private var nextID = 0
    private var isOpen = true

    init(_ file: Int32, onEnd: @escaping @Sendable () -> Void) {
        (self.file, self.onEnd) = (file, onEnd)
        // Without this, writing to a helper that is gone would end the app.
        _ = fcntl(file, F_SETNOSIGPIPE, 1)
        source = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { Darwin.close(file) }
    }

    /// The process that started the helper. Nil if the helper didn't start.
    func open(timeout: Double) async -> Int32? {
        let greeting: Int32? = await wait(timeout) { [self] in
            nextID = 1
            source.resume()
            return 0
        }
        return greeting
    }

    func ask<Value: Codable & Sendable>(_ task: AdminTask, timeout: Double) async -> Value? {
        await wait(timeout) { [self] in
            nextID += 1
            guard isOpen, let line = try? JSONEncoder().encode(Question(id: nextID, task: task)), writeLine(line, to: file) else { return nil }
            return nextID
        }
    }

    func close() { queue.async { self.end() } }

    /// `send` gives the number of the answer to wait for.
    private func wait<Value: Codable & Sendable>(_ timeout: Double, _ send: @escaping @Sendable () -> Int?) async -> Value? {
        let data: Data? = await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let id = send() else { return continuation.resume(returning: nil) }
                waiting[id] = { continuation.resume(returning: $0) }
                queue.asyncAfter(deadline: .now() + timeout) { [self] in waiting.removeValue(forKey: id)?(nil) }
            }
        }
        return data.flatMap { try? JSONDecoder().decode(Answer<Value>.self, from: $0).value }
    }

    private func receive() {
        guard let data = readSome(file) else { return end() }
        for line in lines.add(data) {
            guard let id = try? JSONDecoder().decode(AnswerID.self, from: line).id else { continue }
            waiting.removeValue(forKey: id)?(line)
        }
    }

    private func end() {
        guard isOpen else { return }
        isOpen = false
        source.cancel()
        let left = waiting.values
        waiting = [:]
        left.forEach { $0(nil) }
        onEnd()
    }
}

/// Admin mode: off until the user gives a password to macOS, and off again after Lock or when the app quits.
@MainActor @Observable
public final class Admin {
    public enum State: Sendable, Equatable { case locked, unlocking, unlocked, ended, failed(String) }

    public static let shared = Admin()
    public private(set) var state = State.locked

    // Here, so that every reader can ask, wherever it runs.
    private nonisolated static let link = OSAllocatedUnfairLock<AdminLink?>(initialState: nil)
    nonisolated static var isOn: Bool { link.withLock { $0 != nil } }

    /// Nil when admin mode is off, or if the helper doesn't answer in time.
    nonisolated static func ask<Value: Codable & Sendable>(_ task: AdminTask, timeout: Double = 5) async -> Value? {
        await link.withLock { $0 }?.ask(task, timeout: timeout)
    }

    public func unlock() async {
        guard state != .unlocked, state != .unlocking else { return }
        state = .unlocking
        let started = await Task.detached { AdminStart.start() }.value
        switch started {
        case .cancelled: state = .locked
        case .failed(let reason): state = .failed(reason)
        case .started(let file):
            let link = AdminLink(file) { Task { @MainActor in Admin.shared.ended() } }
            guard let shell = await link.open(timeout: 10) else {
                link.close()
                return state = .failed("macOS did not start admin mode")
            }
            // Otherwise it stays in the list of processes after it has ended.
            DispatchQueue.global(qos: .utility).async { waitpid(shell, nil, 0) }
            Self.link.withLock { $0 = link }
            state = .unlocked
        }
    }

    public func lock() {
        guard state == .unlocked else { return }
        state = .locked
        Self.link.withLock { link in
            link?.close()
            link = nil
        }
    }

    private func ended() {
        guard state == .unlocked else { return }
        Self.link.withLock { $0 = nil }
        state = .ended
    }
}

/// Starts the helper with admin rights, after macOS has asked for the password.
enum AdminStart {
    enum Outcome: Sendable { case started(Int32), cancelled, failed(String) }

    private static let prompt = "Mac Sys Monitor wants to show system processes and stop the ones you choose. This ends when you click Lock or quit."

    /// The helper is in a folder that other programs of the user can change. So root first copies it to a folder of its own, and runs the copy only if it is the right one.
    static let script = """
    d=$(/usr/bin/mktemp -d "$3/macsysmonitor.XXXXXX") || exit 1
    /bin/cp "$1" "$d/AdminHelper"
    s=$(/usr/bin/shasum -a 256 "$d/AdminHelper")
    [ "${s%% *}" = "$2" ] && "$d/AdminHelper"
    /bin/rm -rf "$d"
    """

    static func arguments(helper: String, fingerprint: String, folder: String = "/private/var/root") -> [String] {
        // An empty environment: the user's could change what these tools do.
        ["-i", "/bin/sh", "-p", "-c", script, "sh", helper, fingerprint, folder]
    }

    static func fingerprint(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// Waits for the password, so never on the main thread.
    static func start() -> Outcome {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "AdminHelper"), let data = try? Data(contentsOf: helper) else { return .failed("The app’s helper is missing") }
        // In this order: what was just read is then known to be what we were signed with.
        guard isUnchanged() else { return .failed("The app’s files changed since it started. Quit and open it again") }

        typealias Run = @convention(c) (AuthorizationRef, UnsafePointer<CChar>, UInt32, UnsafePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>) -> OSStatus
        // Deprecated, but the only way without a certificate, and the only one that installs nothing.
        guard let library = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY), let symbol = dlsym(library, "AuthorizationExecuteWithPrivileges") else {
            return .failed("This version of macOS no longer allows admin mode")
        }
        var authorization: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess, let authorization else { return .failed("macOS did not start admin mode") }
        // The password counts once: nothing can use it after this.
        defer { AuthorizationFree(authorization, [.destroyRights]) }
        let status = askPassword(authorization)
        if status == errAuthorizationCanceled { return .cancelled }
        guard status == errAuthorizationSuccess else { return .failed("macOS did not give admin rights") }

        var arguments = arguments(helper: helper.path, fingerprint: fingerprint(data)).map { strdup($0) } + [nil], pipe: UnsafeMutablePointer<FILE>?
        defer { arguments.forEach { free($0) } }
        guard unsafeBitCast(symbol, to: Run.self)(authorization, "/usr/bin/env", 0, &arguments, &pipe) == errAuthorizationSuccess, let pipe else { return .failed("macOS did not start admin mode") }
        defer { fclose(pipe) }
        // Not for the tools that the app starts later: they would keep the helper alive.
        let file = fcntl(fileno(pipe), F_DUPFD_CLOEXEC, 0)
        return file < 0 ? .failed("macOS did not start admin mode") : .started(file)
    }

    private static func askPassword(_ authorization: AuthorizationRef) -> OSStatus {
        kAuthorizationRightExecute.withCString { right in
            kAuthorizationEnvironmentPrompt.withCString { key in
                prompt.withCString { text in
                    var item = AuthorizationItem(name: right, valueLength: 0, value: nil, flags: 0)
                    var words = AuthorizationItem(name: key, valueLength: strlen(text), value: UnsafeMutableRawPointer(mutating: text), flags: 0)
                    return withUnsafeMutablePointer(to: &item) { item in
                        withUnsafeMutablePointer(to: &words) { words in
                            var rights = AuthorizationRights(count: 1, items: item), environment = AuthorizationEnvironment(count: 1, items: words)
                            return AuthorizationCopyRights(authorization, &rights, &environment, [.interactionAllowed, .extendRights, .preAuthorize], nil)
                        }
                    }
                }
            }
        }
    }

    /// The app on disk, its helper included, is still the one that runs. Without the strict check, bytes added to the helper would pass.
    private static func isUnchanged() -> Bool {
        var running: SecCode?, file: SecStaticCode?
        // kSecCSNoNetworkAccess, which Swift doesn't see.
        let offline: UInt32 = 1 << 29
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running, SecCodeCheckValidity(running, SecCSFlags(rawValue: offline), nil) == errSecSuccess,
              SecCodeCopyStaticCode(running, [], &file) == errSecSuccess, let file else { return false }
        return SecStaticCodeCheckValidity(file, SecCSFlags(rawValue: offline | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), nil) == errSecSuccess
    }
}
