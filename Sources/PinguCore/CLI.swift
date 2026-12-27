import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// The `pingu` command line.
///
/// - `pingu send --event <kind> --title <text> [--body <text>] [--project <name>] [--source <name>]
///   [--cwd <path>] [--tmux-pane <id>]` builds an event from flags. `--source`
///   defaults to `cli`. `--cwd` and `--tmux-pane` fill `session.cwd` and
///   `session.tmux_pane`, which tie the event to a terminal.
/// - `pingu send -` reads one JSON event line from stdin and forwards it.
/// - `pingu hook claude` reads a Claude Code hook payload from stdin and
///   sends the mapped event, if any.
/// - `pingu reload` sends SIGHUP to the running daemon, which re-reads its
///   config file. It finds the daemon's process ID in `PinguPaths.pidFile`.
///
/// On macOS and Linux the `pingu` executable also handles `pingu install`
/// and `pingu uninstall` before it calls `run`. They are listed in `usage`
/// there.
///
/// A usage error prints usage to stderr and exits 2. `pingu reload` prints
/// an error to stderr and exits 1 when the daemon is not running or cannot
/// be signalled. Everything else, including a missing daemon, exits 0 and
/// prints nothing. `pingu hook` never writes to stdout, because Claude Code
/// can read a hook's stdout as a decision.
public enum PinguCLI {
    /// What the CLI reads from and writes to. Tests replace each part.
    public struct IO: Sendable {
        public var environment: [String: String]
        public var readStdin: @Sendable () -> Data
        public var stdout: @Sendable (String) -> Void
        public var stderr: @Sendable (String) -> Void
        /// Finds the terminal device the process runs under.
        public var tty: @Sendable () -> String?
        /// Delivers one line to the daemon socket.
        public var send: @Sendable (Data, URL) -> Void
        /// Reports whether a daemon is accepting connections on the socket.
        /// By default it tries to connect.
        public var isDaemonRunning: @Sendable (URL) -> Bool
        /// Sends a signal to a process ID. Returns false when it fails.
        public var signal: @Sendable (Int32, Int32) -> Bool

        public init(
            environment: [String: String],
            readStdin: @escaping @Sendable () -> Data,
            stdout: @escaping @Sendable (String) -> Void,
            stderr: @escaping @Sendable (String) -> Void,
            tty: @escaping @Sendable () -> String?,
            send: @escaping @Sendable (Data, URL) -> Void,
            isDaemonRunning: (@Sendable (URL) -> Bool)? = nil,
            signal: @escaping @Sendable (Int32, Int32) -> Bool = { kill(pid_t($0), $1) == 0 }
        ) {
            self.environment = environment
            self.readStdin = readStdin
            self.stdout = stdout
            self.stderr = stderr
            self.tty = tty
            self.send = send
            self.isDaemonRunning = isDaemonRunning ?? { UnixSocket.isAnswering(path: $0.path) }
            self.signal = signal
        }

        /// The real process: environment, stdin, stdout, stderr, and the socket.
        public static var process: IO {
            IO(
                environment: ProcessInfo.processInfo.environment,
                readStdin: { FileHandle.standardInput.readDataToEndOfFile() },
                stdout: { FileHandle.standardOutput.write(Data($0.utf8)) },
                stderr: { FileHandle.standardError.write(Data($0.utf8)) },
                tty: Terminal.currentTTY,
                send: { line, socket in SocketClient.send(line, to: socket) })
        }
    }

    public static let usage = """
        usage: pingu send --event <kind> --title <text> [--body <text>] [--project <name>] [--source <name>]
                          [--cwd <path>] [--tmux-pane <id>]
               pingu send -
               pingu hook claude
               pingu reload
        \(platformUsage)
        kinds: \(EventKind.allCases.map(\.rawValue).joined(separator: ", "))

        """

    #if os(macOS) || os(Linux)
        /// Commands the macOS and Linux `pingu` executables add, which manage the
        /// launchd agent or the systemd user unit.
        static let platformUsage = "       pingu install\n       pingu uninstall\n"
    #else
        static let platformUsage = ""
    #endif

    /// Exit status for a usage error.
    public static let usageExitCode: Int32 = 2

    /// Runs the command in `arguments`, which excludes the program name.
    /// Returns the process exit status.
    public static func run(_ arguments: [String], io: IO) -> Int32 {
        switch arguments.first {
        case "send":
            return send(Array(arguments.dropFirst()), io: io)
        case "hook":
            return hook(Array(arguments.dropFirst()), io: io)
        case "reload":
            return reload(Array(arguments.dropFirst()), io: io)
        case "help", "-h", "--help":
            io.stdout(usage)
            return 0
        default:
            return usageError(io)
        }
    }

    private static func send(_ arguments: [String], io: IO) -> Int32 {
        let socket = PinguPaths.socket(environment: io.environment)

        if arguments == ["-"] {
            let input = io.readStdin()
            let line = input.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first ?? Data()
            if !line.isEmpty {
                io.send(Data(line), socket)
            }
            return 0
        }

        let allowed: Set<String> = ["event", "title", "body", "project", "source", "cwd", "tmux-pane"]
        guard let flags = parseFlags(arguments, allowed: allowed),
            let kindName = flags["event"], let kind = EventKind(rawValue: kindName),
            let title = flags["title"]
        else {
            return usageError(io)
        }

        let session = SessionInfo(cwd: flags["cwd"], tmuxPane: flags["tmux-pane"])
        let event = Event(
            source: flags["source"] ?? "cli", event: kind, title: title, body: flags["body"],
            project: flags["project"],
            session: session == SessionInfo() ? nil : session)
        if let line = try? event.encodedLine() {
            io.send(line, socket)
        }
        return 0
    }

    private static func hook(_ arguments: [String], io: IO) -> Int32 {
        guard arguments == ["claude"] else { return usageError(io) }
        // Every path below exits 0 and writes nothing to stdout, whatever the input.
        let payload = io.readStdin()
        guard let event = ClaudeHook.map(payload: payload, environment: io.environment, tty: io.tty()),
            let line = try? event.encodedLine()
        else {
            return 0
        }
        io.send(line, PinguPaths.socket(environment: io.environment))
        return 0
    }

    /// Sends SIGHUP to the daemon. The daemon logs whether the reload worked.
    ///
    /// The pid file stays behind when the daemon is killed, and its process
    /// ID may belong to another program by now. So the daemon must answer on
    /// the socket before anything is signalled.
    private static func reload(_ arguments: [String], io: IO) -> Int32 {
        guard arguments.isEmpty else { return usageError(io) }
        let socket = PinguPaths.socket(environment: io.environment)
        guard io.isDaemonRunning(socket) else {
            io.stderr("pingu: pingud is not running\n")
            return 1
        }
        let pidFile = PinguPaths.pidFile(socket: socket)
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
            let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else {
            io.stderr("pingu: cannot read pingud's pid from \(pidFile.path)\n")
            return 1
        }
        guard io.signal(pid, SIGHUP) else {
            io.stderr("pingu: cannot signal pingud (pid \(pid))\n")
            return 1
        }
        return 0
    }

    /// Parses `--name value` and `--name=value` pairs. Returns nil for an
    /// unknown flag, a missing value, or a stray argument.
    private static func parseFlags(_ arguments: [String], allowed: Set<String>) -> [String: String]? {
        var flags: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("--") else { return nil }
            let body = argument.dropFirst(2)
            let name: String
            let value: String
            if let equals = body.firstIndex(of: "=") {
                name = String(body[..<equals])
                value = String(body[body.index(after: equals)...])
            } else {
                name = String(body)
                index += 1
                guard index < arguments.count else { return nil }
                value = arguments[index]
            }
            guard allowed.contains(name) else { return nil }
            flags[name] = value
            index += 1
        }
        return flags
    }

    private static func usageError(_ io: IO) -> Int32 {
        io.stderr(usage)
        return usageExitCode
    }
}
