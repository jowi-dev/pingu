import Foundation
import PinguCore
import Testing

/// Polls `condition` every 10ms for up to two seconds.
func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<200 {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@Suite(.serialized) struct DaemonTests {
    /// Starts a daemon on a fresh socket and returns it with its task.
    func startDaemon(
        in dir: TemporaryDirectory, config: PinguConfig = PinguConfig(), handlers extra: [any OutputHandler] = [],
        log: LogCollector = LogCollector()
    ) async throws -> (socket: URL, log: EventLogHandler, task: Task<Void, any Error>) {
        let socket = dir.url.appendingPathComponent("state/pingud.sock")
        let eventLog = EventLogHandler(url: PinguPaths.eventLog(socket: socket))
        let daemon = PinguDaemon(socket: socket, config: config, handlers: [eventLog] + extra, log: log.append)
        let task = Task { try await daemon.run() }
        let ready = try await eventually { FileManager.default.fileExists(atPath: socket.path) }
        try #require(ready, "daemon never created its socket")
        return (socket, eventLog, task)
    }

    func logLines(_ handler: EventLogHandler) -> [String] {
        let text = (try? String(contentsOf: handler.url, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    @Test func receivedEventReachesLogAndHandlers() async throws {
        let dir = try TemporaryDirectory()
        let recorder = RecordingHandler()
        let (socket, eventLog, task) = try await startDaemon(in: dir, handlers: [recorder])
        defer { task.cancel() }

        let line = Data(#"{"source":"cli","event":"job_done","title":"Built"}"#.utf8)
        #expect(SocketClient.send(line, to: socket))

        #expect(try await eventually { logLines(eventLog).count == 1 })
        let logged = try Event.decode(line: Data(logLines(eventLog)[0].utf8))
        #expect(logged.title == "Built")
        #expect(logged.time != nil)
        #expect(try await eventually { await recorder.events.count == 1 })
    }

    @Test func stateDirectoryIsPrivate() async throws {
        let dir = try TemporaryDirectory()
        let (socket, _, task) = try await startDaemon(in: dir)
        defer { task.cancel() }
        let attributes = try FileManager.default.attributesOfItem(atPath: socket.deletingLastPathComponent().path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test func skipsMalformedAndOversizedLinesAndKeepsRunning() async throws {
        let dir = try TemporaryDirectory()
        let log = LogCollector()
        let (socket, eventLog, task) = try await startDaemon(in: dir, log: log)
        defer { task.cancel() }

        #expect(SocketClient.send(Data("garbage".utf8), to: socket))
        let huge = Data(repeating: UInt8(ascii: "x"), count: EventPipeline.maxLineBytes + 10)
        SocketClient.send(huge, to: socket, timeoutMs: 1000)
        #expect(try await eventually { log.lines.count == 2 })

        #expect(SocketClient.send(Data(#"{"source":"a","event":"error","title":"after"}"#.utf8), to: socket))
        #expect(try await eventually { logLines(eventLog).count == 1 })
    }

    @Test func disabledKindNeverReachesLog() async throws {
        let dir = try TemporaryDirectory()
        let (socket, eventLog, task) = try await startDaemon(
            in: dir, config: PinguConfig(disabledKinds: [.sessionStart]))
        defer { task.cancel() }

        SocketClient.send(Data(#"{"source":"a","event":"session_start","title":"off"}"#.utf8), to: socket)
        SocketClient.send(Data(#"{"source":"a","event":"job_done","title":"on"}"#.utf8), to: socket)
        #expect(try await eventually { logLines(eventLog).count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(logLines(eventLog).count == 1)
        #expect(logLines(eventLog)[0].contains(#""title":"on""#))
    }

    @Test func secondDaemonOnSameSocketFails() async throws {
        let dir = try TemporaryDirectory()
        let (socket, _, task) = try await startDaemon(in: dir)
        defer { task.cancel() }

        let second = PinguDaemon(socket: socket, config: PinguConfig(), handlers: [], log: { _ in })
        await #expect(throws: PinguDaemon.StartError.self) { try await second.run() }
        #expect(SocketClient.send(Data(#"{"source":"a","event":"job_done","title":"t"}"#.utf8), to: socket))
    }

    @Test func removesStaleSocketFile() async throws {
        let dir = try TemporaryDirectory()
        let socket = dir.url.appendingPathComponent("state/pingud.sock")
        try FileManager.default.createDirectory(
            at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: socket)

        // The stale file already exists, so startDaemon may return before the
        // daemon binds. Retry the send until the daemon answers.
        let (_, _, task) = try await startDaemon(in: dir)
        defer { task.cancel() }
        let line = Data(#"{"source":"a","event":"job_done","title":"t"}"#.utf8)
        #expect(try await eventually { SocketClient.send(line, to: socket) })
    }

    @Test func cancellingRemovesSocket() async throws {
        let dir = try TemporaryDirectory()
        let (socket, _, task) = try await startDaemon(in: dir)
        task.cancel()
        _ = await task.result
        #expect(!FileManager.default.fileExists(atPath: socket.path))
    }

    @Test func lineSentJustBeforeCancelStillReachesLog() async throws {
        let dir = try TemporaryDirectory()
        let (socket, eventLog, task) = try await startDaemon(in: dir)

        #expect(SocketClient.send(Data(#"{"source":"a","event":"job_done","title":"last"}"#.utf8), to: socket))
        task.cancel()
        _ = await task.result

        #expect(logLines(eventLog).count == 1)
    }

    @Test func clientWithoutDaemonReturnsQuickly() throws {
        let dir = try TemporaryDirectory()
        let socket = dir.url.appendingPathComponent("missing.sock")
        let start = ContinuousClock.now
        #expect(!SocketClient.send(Data("{}".utf8), to: socket))
        #expect(ContinuousClock.now - start < .milliseconds(200))
    }

    @Test func pidFileHoldsTheDaemonPidWhileItRuns() async throws {
        let dir = try TemporaryDirectory()
        let (socket, _, task) = try await startDaemon(in: dir)
        let pidFile = PinguPaths.pidFile(socket: socket)
        let text = try String(contentsOf: pidFile, encoding: .utf8)
        #expect(text == "\(ProcessInfo.processInfo.processIdentifier)\n")

        task.cancel()
        _ = try? await task.value
        #expect(!FileManager.default.fileExists(atPath: pidFile.path), "a stopped daemon removes its pid file")
    }

    @Test func reloadReachesTheHandlers() async throws {
        let dir = try TemporaryDirectory()
        let socket = dir.url.appendingPathComponent("state/pingud.sock")
        let recorder = ReloadRecordingHandler()
        let daemon = PinguDaemon(socket: socket, config: PinguConfig(), handlers: [recorder], log: { _ in })
        let task = Task { try await daemon.run() }
        defer { task.cancel() }
        await daemon.reload(PinguConfig(soundVolume: 0.9))
        #expect(try await eventually { await recorder.items == [.config(0.9)] })
    }
}
