import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// How a process ended.
public enum ProcessExit: Equatable, Sendable {
    /// The process exited on its own with this status.
    case exited(Int32)
    /// A signal with this number ended the process.
    case signaled(Int32)
}

/// A process started by a `ProcessRunner`.
public protocol RunningProcess: Sendable {
    /// Waits until the process ends and returns how it ended.
    func waitForExit() async -> ProcessExit
    /// Ends the process with SIGKILL. Does nothing once it has ended.
    func kill()
}

/// Starts the processes that command forwards run. Tests inject a fake one.
public protocol ProcessRunner: Sendable {
    /// Starts `command` and writes `input` to its stdin, then closes stdin.
    func start(command: String, input: Data) throws -> any RunningProcess
}

/// Runs commands through `/bin/sh -c`. The command's stdout is discarded and
/// its stderr goes to the daemon's stderr.
public struct ShellProcessRunner: ProcessRunner {
    public init() {}

    public func launch(command: String, input: Data) throws -> ShellProcess {
        try ShellProcess(command: command, input: input)
    }

    public func start(command: String, input: Data) throws -> any RunningProcess {
        try launch(command: command, input: input)
    }
}

/// A `/bin/sh -c` process started with Foundation's `Process`.
public final class ShellProcess: RunningProcess, @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var exit: ProcessExit?
    private var waiters: [CheckedContinuation<ProcessExit, Never>] = []

    public var processIdentifier: Int32 { process.processIdentifier }

    init(command: String, input: Data) throws {
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = FileHandle.nullDevice
        let stdin = Pipe()
        process.standardInput = stdin
        process.terminationHandler = { process in
            self.finished(
                process.terminationReason == .uncaughtSignal
                    ? .signaled(process.terminationStatus) : .exited(process.terminationStatus))
        }
        try process.run()

        // A command that exits without reading stdin makes the write fail with
        // EPIPE. On macOS the pipe is set to report that as an error instead of
        // raising SIGPIPE. On Linux the daemon relies on ignoring SIGPIPE.
        let writer = stdin.fileHandleForWriting
        #if canImport(Darwin)
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        // The write runs off the caller's task so that a command that never
        // reads a large input cannot block the timeout.
        DispatchQueue.global().async {
            try? writer.write(contentsOf: input)
            try? writer.close()
        }
    }

    public func waitForExit() async -> ProcessExit {
        await withCheckedContinuation { continuation in
            let ended: ProcessExit? = lock.withLock {
                if exit == nil { waiters.append(continuation) }
                return exit
            }
            if let ended { continuation.resume(returning: ended) }
        }
    }

    public func kill() {
        let running = lock.withLock { exit == nil }
        if running {
            sendKill(process.processIdentifier)
        }
    }

    private func finished(_ result: ProcessExit) {
        let pending = lock.withLock {
            exit = result
            defer { waiters = [] }
            return waiters
        }
        for waiter in pending {
            waiter.resume(returning: result)
        }
        process.terminationHandler = nil
    }
}

private func sendKill(_ pid: Int32) {
    #if canImport(Darwin)
        _ = Darwin.kill(pid, SIGKILL)
    #elseif canImport(Glibc)
        _ = Glibc.kill(pid, SIGKILL)
    #endif
}

/// Forwards each event to a shell command, which reads the event as one JSON
/// line on stdin.
///
/// The handler waits for the command to end before it takes the next event,
/// so a forward runs one command at a time. It kills a command that runs
/// longer than `timeout`. Failures are logged and dropped, never retried.
/// Log lines name the command and the reason, never the event's content.
public struct CommandForwardHandler: OutputHandler {
    public let command: String
    private let timeout: Duration
    private let runner: any ProcessRunner
    private let log: @Sendable (String) -> Void

    /// - Parameters:
    ///   - command: the shell command, run through `/bin/sh -c`.
    ///   - timeout: how long the command may run before it is killed.
    ///   - runner: starts the process, injectable for tests.
    ///   - log: where failures are reported, stderr by default.
    public init(
        command: String,
        timeout: Duration = Forward.defaultTimeout,
        runner: any ProcessRunner = ShellProcessRunner(),
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.command = command
        self.timeout = timeout
        self.runner = runner
        self.log = log
    }

    public func handle(_ event: Event) async {
        let name = "pingud: forward command \"\(command)\""
        let process: any RunningProcess
        do {
            var line = try event.encodedLine()
            line.append(UInt8(ascii: "\n"))
            process = try runner.start(command: command, input: line)
        } catch {
            log("\(name) failed to start: \(error)")
            return
        }

        let timeout = self.timeout
        // The first child to finish decides the outcome: the process ending
        // gives its exit, and the sleep ending gives nil, meaning a timeout.
        let exit = await withTaskGroup(of: ProcessExit?.self) { group -> ProcessExit? in
            group.addTask { await process.waitForExit() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            if first == nil {
                // Killing the process lets the waiting child finish, so the
                // group can return.
                process.kill()
            }
            group.cancelAll()
            return first
        }

        switch exit {
        case nil:
            log("\(name) timed out after \(timeout); killed it")
        case .exited(0):
            break
        case .exited(let status):
            log("\(name) exited with status \(status)")
        case .signaled(let signal):
            log("\(name) was ended by signal \(signal)")
        }
    }
}
