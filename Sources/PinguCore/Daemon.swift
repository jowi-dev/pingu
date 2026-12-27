import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// The pingu daemon: listens on the socket and feeds each received line
/// through an `EventPipeline` to the output handlers.
///
/// The `pingud` executable builds the handler list and calls `run()`. Other
/// platforms or later tickets add handlers without changing this type.
public final class PinguDaemon: Sendable {
    public enum StartError: Error, CustomStringConvertible {
        case alreadyRunning(String)
        case socket(String)

        public var description: String {
            switch self {
            case .alreadyRunning(let path): "another pingud is already listening on \(path)"
            case .socket(let reason): "cannot listen: \(reason)"
            }
        }
    }

    /// How long the daemon waits for a client to send its line, in milliseconds.
    static let readTimeoutMs: Int32 = 1000

    private let socketURL: URL
    private let pipeline: EventPipeline
    private let log: @Sendable (String) -> Void

    public init(
        socket: URL,
        config: PinguConfig,
        handlers: [any OutputHandler],
        log: @escaping @Sendable (String) -> Void = StandardError.write
    ) {
        self.socketURL = socket
        self.pipeline = EventPipeline(config: config, handlers: handlers, log: log)
        self.log = log
    }

    /// Uses `config` for the events received from now on. pingud calls it
    /// when it reloads the config file on SIGHUP.
    public func reload(_ config: PinguConfig) async {
        await pipeline.apply(config)
    }

    /// Listens until the calling task is cancelled, then removes the socket
    /// and the pid file and waits for the handlers to finish queued events.
    ///
    /// Once the socket is listening, the daemon writes its process ID to
    /// `PinguPaths.pidFile`, so `pingu reload` can signal it.
    ///
    /// Throws `StartError` when the socket cannot be set up or another daemon
    /// already answers on it.
    public func run() async throws {
        let listener = try openListener()
        let path = socketURL.path
        let pidFile = PinguPaths.pidFile(socket: socketURL)
        do {
            try Data("\(getpid())\n".utf8).write(to: pidFile)
        } catch {
            log("pingud: cannot write \(pidFile.path): \(error.localizedDescription)")
        }
        let (lines, continuation) = AsyncStream<Data>.makeStream()
        let acceptor = Acceptor(fd: listener, lines: continuation, log: log)
        acceptor.start()

        // The stream is read in a separate task that cancellation does not
        // reach. An AsyncStream ends as soon as the task reading it is
        // cancelled, which would drop lines that readers yield during
        // shutdown. Cancelling run() stops the acceptor instead, and the
        // acceptor finishes the stream after its last reader has yielded.
        let consumer = Task {
            for await line in lines {
                await pipeline.receive(line)
            }
        }
        await withTaskCancellationHandler {
            await consumer.value
        } onCancel: {
            acceptor.stop()
        }

        unlink(path)
        unlink(pidFile.path)
        await pipeline.finish()
    }

    /// Creates the state directory, clears a stale socket, and returns a
    /// listening descriptor.
    private func openListener() throws -> Int32 {
        let path = socketURL.path
        let directory = socketURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw StartError.socket("cannot create \(directory.path): \(error.localizedDescription)")
        }

        if FileManager.default.fileExists(atPath: path) {
            if UnixSocket.isAnswering(path: path) {
                throw StartError.alreadyRunning(path)
            }
            unlink(path)
        }

        do {
            let fd = try UnixSocket.makeSocket()
            let bound = try UnixSocket.withAddress(path) { address, length in bind(fd, address, length) }
            guard bound == 0, listen(fd, 64) == 0 else {
                let code = errno
                close(fd)
                throw UnixSocket.Failure(operation: "bind", code: code)
            }
            chmod(path, 0o600)
            return fd
        } catch {
            throw StartError.socket("\(error)")
        }
    }
}

/// Accepts connections on a background thread and yields one line per
/// connection. Polls so that `stop()` takes effect within 100ms.
private final class Acceptor: @unchecked Sendable {
    private let fd: Int32
    private let lines: AsyncStream<Data>.Continuation
    private let log: @Sendable (String) -> Void
    private let readers = DispatchQueue(label: "pingud.readers", attributes: .concurrent)
    private let lock = NSLock()
    private var stopped = false

    init(fd: Int32, lines: AsyncStream<Data>.Continuation, log: @escaping @Sendable (String) -> Void) {
        self.fd = fd
        self.lines = lines
        self.log = log
    }

    func start() {
        let thread = Thread { [self] in loop() }
        thread.name = "pingud.accept"
        thread.start()
    }

    func stop() {
        lock.withLock { stopped = true }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func loop() {
        while !isStopped {
            guard UnixSocket.waitFor(fd, events: Int16(POLLIN), timeoutMs: 100) else { continue }
            let client = accept(fd, nil, nil)
            guard client >= 0 else { continue }
            readers.async { [lines] in
                let line = UnixSocket.readLine(client, limit: EventPipeline.maxLineBytes, timeoutMs: PinguDaemon.readTimeoutMs)
                close(client)
                if !line.isEmpty {
                    lines.yield(line)
                }
            }
        }
        close(fd)
        // Let readers that are still running yield their lines first.
        readers.sync(flags: .barrier) {}
        lines.finish()
    }
}
