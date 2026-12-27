import Foundation
import PinguCore
import Testing

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// A `pingu reload` run against a socket path in a temp dir, with a fake
/// liveness check and a fake `kill`, so no real process gets a signal.
final class ReloadProcess: @unchecked Sendable {
    let dir: TemporaryDirectory
    let fake: FakeProcess
    let running: Bool
    let signalSucceeds: Bool
    private let lock = NSLock()
    private var sentSignals: [(pid: Int32, signal: Int32)] = []

    init(running: Bool = true, signalSucceeds: Bool = true) throws {
        dir = try TemporaryDirectory()
        fake = FakeProcess(environment: ["HOME": "/home/me", "PINGU_SOCKET": dir.url.appendingPathComponent("p.sock").path])
        self.running = running
        self.signalSucceeds = signalSucceeds
    }

    var socket: URL { dir.url.appendingPathComponent("p.sock") }
    var signals: [(pid: Int32, signal: Int32)] { lock.withLock { sentSignals } }

    func writePidFile(_ text: String) throws {
        try Data(text.utf8).write(to: PinguPaths.pidFile(socket: socket))
    }

    func run(_ arguments: String...) -> Int32 {
        var io = fake.io
        io.isDaemonRunning = { [running] _ in running }
        io.signal = { pid, signal in
            self.lock.withLock { self.sentSignals.append((pid, signal)) }
            return self.signalSucceeds
        }
        return PinguCLI.run(arguments, io: io)
    }
}

@Suite struct CLIReloadTests {
    @Test func sendsSIGHUPToThePidInThePidFile() throws {
        let process = try ReloadProcess()
        try process.writePidFile("4242\n")
        #expect(process.run("reload") == 0)
        #expect(process.signals.map(\.pid) == [4242])
        #expect(process.signals.map(\.signal) == [SIGHUP])
        #expect(process.fake.stdout.isEmpty && process.fake.stderr.isEmpty)
    }

    @Test func daemonNotRunningIsAnErrorAndSignalsNothing() throws {
        let process = try ReloadProcess(running: false)
        try process.writePidFile("4242\n")
        #expect(process.run("reload") == 1)
        #expect(process.signals.isEmpty, "a stale pid file must not signal whatever process has that pid now")
        #expect(process.fake.stderr == "pingu: pingud is not running\n")
    }

    @Test(arguments: [nil, "", "abc", "0", "-5"])
    func missingOrBadPidFileIsAnError(_ contents: String?) throws {
        let process = try ReloadProcess()
        if let contents { try process.writePidFile(contents) }
        #expect(process.run("reload") == 1)
        #expect(process.signals.isEmpty)
        #expect(process.fake.stderr == "pingu: cannot read pingud's pid from \(PinguPaths.pidFile(socket: process.socket).path)\n")
    }

    @Test func failedSignalIsAnError() throws {
        let process = try ReloadProcess(signalSucceeds: false)
        try process.writePidFile("4242")
        #expect(process.run("reload") == 1)
        #expect(process.fake.stderr == "pingu: cannot signal pingud (pid 4242)\n")
    }

    @Test func extraArgumentsAreAUsageError() throws {
        let process = try ReloadProcess()
        #expect(process.run("reload", "now") == 2)
        #expect(process.fake.stderr.hasPrefix("usage: pingu"))
    }

    @Test func usageListsReload() {
        #expect(PinguCLI.usage.contains("pingu reload"))
    }
}
