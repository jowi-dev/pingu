import Foundation
import PinguCore
import Testing

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// A process that exits with a set status, or runs until it is killed.
final class FakeChildProcess: RunningProcess, @unchecked Sendable {
    private let lock = NSLock()
    private var exit: ProcessExit?
    private var waiters: [CheckedContinuation<ProcessExit, Never>] = []
    private(set) var killed = false

    init(exit: ProcessExit?) { self.exit = exit }

    func waitForExit() async -> ProcessExit {
        await withCheckedContinuation { continuation in
            let ready: ProcessExit? = lock.withLock {
                if exit == nil { waiters.append(continuation) }
                return exit
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }

    func kill() {
        let pending = lock.withLock {
            killed = true
            exit = exit ?? .signaled(SIGKILL)
            defer { waiters = [] }
            return waiters
        }
        for waiter in pending { waiter.resume(returning: .signaled(SIGKILL)) }
    }
}

/// Records what it was asked to run and hands back fake processes.
final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    struct Failure: Error, CustomStringConvertible { var description: String { "no such shell" } }

    private let lock = NSLock()
    private let exit: ProcessExit?
    private let fails: Bool
    private var started: [(command: String, input: Data, process: FakeChildProcess)] = []

    /// - Parameters:
    ///   - exit: how each process ends, or `nil` for one that hangs until killed.
    ///   - fails: whether starting a process throws.
    init(exit: ProcessExit? = .exited(0), fails: Bool = false) {
        self.exit = exit
        self.fails = fails
    }

    var runs: [(command: String, input: Data, process: FakeChildProcess)] { lock.withLock { started } }

    func start(command: String, input: Data) throws -> any RunningProcess {
        if fails { throw Failure() }
        let process = FakeChildProcess(exit: exit)
        lock.withLock { started.append((command, input, process)) }
        return process
    }
}

/// Starts real processes and keeps them so a test can check their pids.
final class KeepingRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var started: [ShellProcess] = []
    var processes: [ShellProcess] { lock.withLock { started } }

    func start(command: String, input: Data) throws -> any RunningProcess {
        let process = try ShellProcessRunner().launch(command: command, input: input)
        lock.withLock { started.append(process) }
        return process
    }
}

@Suite struct CommandForwardHandlerTests {
    let event = Event(source: "claude", event: .needsInput, title: "secret title", time: "2026-12-22T00:00:00Z")

    @Test func writesEventLineToCommandStdin() async throws {
        let runner = FakeProcessRunner()
        let logs = LogCollector()
        let handler = CommandForwardHandler(command: "notify-me", runner: runner, log: logs.append)

        await handler.handle(event)

        let runs = runner.runs
        #expect(runs.count == 1)
        #expect(runs.first?.command == "notify-me")
        var expected = try event.encodedLine()
        expected.append(UInt8(ascii: "\n"))
        #expect(runs.first?.input == expected)
        #expect(logs.lines.isEmpty)
    }

    @Test func killsHungCommandAtTimeout() async {
        let runner = FakeProcessRunner(exit: nil)
        let logs = LogCollector()
        let handler = CommandForwardHandler(
            command: "hang", timeout: .milliseconds(50), runner: runner, log: logs.append)

        let started = ContinuousClock.now
        await handler.handle(event)

        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(runner.runs.first?.process.killed == true)
        #expect(logs.lines == [#"pingud: forward command "hang" timed out after 0.05 seconds; killed it"#])
    }

    @Test func logsNonzeroExitWithoutEventContent() async {
        let logs = LogCollector()
        let handler = CommandForwardHandler(command: "false", runner: FakeProcessRunner(exit: .exited(3)), log: logs.append)
        await handler.handle(event)
        #expect(logs.lines == [#"pingud: forward command "false" exited with status 3"#])
        #expect(!logs.lines.joined().contains("secret"))
    }

    @Test func logsStartFailure() async {
        let logs = LogCollector()
        let handler = CommandForwardHandler(command: "x", runner: FakeProcessRunner(fails: true), log: logs.append)
        await handler.handle(event)
        #expect(logs.lines == [#"pingud: forward command "x" failed to start: no such shell"#])
    }

    @Test func realShellReadsEventOnStdin() async throws {
        let dir = try TemporaryDirectory()
        let out = dir.url.appendingPathComponent("out")
        let logs = LogCollector()
        let handler = CommandForwardHandler(command: "cat > '\(out.path)'", log: logs.append)

        await handler.handle(event)

        var expected = try event.encodedLine()
        expected.append(UInt8(ascii: "\n"))
        #expect(try Data(contentsOf: out) == expected)
        #expect(logs.lines.isEmpty)
    }

    @Test func realHungShellIsKilledAtTimeout() async throws {
        let runner = KeepingRunner()
        let logs = LogCollector()
        let handler = CommandForwardHandler(
            command: "sleep 30", timeout: .milliseconds(200), runner: runner, log: logs.append)

        let started = ContinuousClock.now
        await handler.handle(event)

        #expect(ContinuousClock.now - started < .seconds(5))
        let pid = try #require(runner.processes.first).processIdentifier
        errno = 0
        #expect(kill(pid, 0) == -1 && errno == ESRCH, "the process is gone")
        #expect(logs.lines.count == 1)
        #expect(logs.lines.first?.contains("timed out") == true)
    }
}
